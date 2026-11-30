/* Starting a program in a session of its own.
 *
 * A program that opens /dev/tty itself, as ssh and sudo do, can ask a question
 * behind herd's progress display, and nothing answers it. Standard input is
 * closed and Git and ssh are told not to prompt, but neither reaches a program
 * that opens the terminal on its own. A process in a new session has no
 * controlling terminal, so that open fails at once.
 *
 * Janet's os/spawn calls posix_spawn but gives it no attributes, so it cannot
 * ask for a new session. This module starts the program with fork, setsid and
 * execve, and gives back pipes in the form Janet reads: streams for the
 * standard output and standard error of the child. It does not use
 * posix_spawn, since the flag for a new session and the call that changes the
 * directory exist on some systems only, and the systems that have them differ
 * in where they search for the program. One path serves every system.
 *
 * The child calls only functions that are safe in a signal handler, since
 * Janet has other threads and fork copies none of them. For the same reason
 * everything the child needs, the path of the program among it, is made
 * before the fork.
 *
 * The child is the leader of its session and of its process group, so kill
 * with a negative pid reaches the programs it started too.
 */
/* fork, setsid and kill are POSIX. A strict C mode hides them unless asked. */
#define _POSIX_C_SOURCE 200809L

#include <janet.h>
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

/* A strict C mode hides NSIG. Signal numbers past the last one fail harmlessly. */
#ifndef NSIG
#define NSIG 65
#endif

/* A pipe whose ends close in any child that does not dup2 one of them. */
static int make_pipe(int fds[2]) {
    if (pipe(fds) != 0) {
        return errno;
    }
    for (int i = 0; i < 2; i++) {
        if (fcntl(fds[i], F_SETFD, FD_CLOEXEC) == -1) {
            int reason = errno;
            close(fds[0]);
            close(fds[1]);
            return reason;
        }
    }
    return 0;
}

/* The descriptor behind a Janet stream or file given as input, or -1. */
static int input_descriptor(Janet value) {
    void *abstract = janet_unwrap_abstract(value);
    if (janet_abstract_type(abstract) == &janet_stream_type) {
        return ((JanetStream *) abstract)->handle;
    }
    if (janet_abstract_type(abstract) == &janet_file_type) {
        return fileno(((JanetFile *) abstract)->file);
    }
    return -1;
}

static void free_strings(char **items) {
    for (char **item = items; *item != NULL; item++) {
        free(*item);
    }
    free(items);
}

/* The "NAME=value" strings of a Janet dictionary, ended by a null. */
static char **environment_from(JanetDictView view) {
    char **envp = calloc((size_t) view.cap + 1, sizeof(char *));
    if (envp == NULL) janet_panic("out of memory");
    size_t count = 0;
    for (int32_t i = 0; i < view.cap; i++) {
        const JanetKV *kv = &view.kvs[i];
        if (janet_checktype(kv->key, JANET_NIL)) continue;
        if (!janet_checktypes(kv->key, JANET_TFLAG_BYTES) ||
            !janet_checktypes(kv->value, JANET_TFLAG_BYTES)) {
            free_strings(envp);
            janet_panic("environment keys and values must be strings");
        }
        JanetByteView name = janet_getbytes(&kv->key, 0);
        JanetByteView text = janet_getbytes(&kv->value, 0);
        size_t size = (size_t) name.len + 1 + (size_t) text.len + 1;
        char *entry = malloc(size);
        if (entry == NULL) {
            free_strings(envp);
            janet_panic("out of memory");
        }
        memcpy(entry, name.bytes, (size_t) name.len);
        entry[name.len] = '=';
        memcpy(entry + name.len + 1, text.bytes, (size_t) text.len);
        entry[size - 1] = '\0';
        envp[count++] = entry;
    }
    return envp;
}

/* The path of the program that execvp would run, as a new string, or NULL
 * with the error number in `error`: EACCES when a file of that name is there
 * but cannot be run, as execvp says, and ENOENT when none is. The string is
 * for use after the change to `cwd`, so it may be relative. Relative entries
 * of PATH, and the empty entry, mean directories below `cwd`, as they do for
 * a shell that has changed directory. Searching here, before any fork, keeps
 * malloc out of the child. The PATH is that of herd. */
static char *find_program(const char *name, const char *cwd, int *error) {
    *error = ENOENT;
    if (strchr(name, '/') != NULL) {
        char *copy = strdup(name);
        if (copy == NULL) *error = ENOMEM;
        return copy;
    }
    const char *path = getenv("PATH");
    if (path == NULL) path = "/usr/bin:/bin";
    size_t name_size = strlen(name);
    size_t path_size = strlen(path);
    size_t cwd_size = cwd != NULL ? strlen(cwd) : 0;
    char *candidate = malloc(path_size + name_size + 2);
    char *checked = malloc(cwd_size + 1 + path_size + name_size + 2);
    if (candidate == NULL || checked == NULL) {
        free(candidate);
        free(checked);
        *error = ENOMEM;
        return NULL;
    }
    const char *start = path;
    for (;;) {
        const char *end = strchr(start, ':');
        size_t length = end ? (size_t) (end - start) : strlen(start);
        /* An empty entry of PATH means the current directory. */
        if (length == 0) {
            memcpy(candidate, name, name_size + 1);
        } else {
            memcpy(candidate, start, length);
            candidate[length] = '/';
            memcpy(candidate + length + 1, name, name_size + 1);
        }
        const char *where = candidate;
        if (cwd != NULL && candidate[0] != '/') {
            snprintf(checked, cwd_size + 1 + path_size + name_size + 2,
                     "%s/%s", cwd, candidate);
            where = checked;
        }
        struct stat info;
        if (stat(where, &info) == 0 && S_ISREG(info.st_mode)) {
            if (access(where, X_OK) == 0) {
                free(checked);
                return candidate;
            }
            *error = EACCES;
        }
        if (end == NULL) break;
        start = end + 1;
    }
    free(candidate);
    free(checked);
    return NULL;
}

/* Start the program with fork, setsid and execve. Return 0, or an error
 * number. A second pipe tells the parent when the exec fails: it closes when
 * the exec succeeds, and carries the error number when it does not. */
static int start_child(pid_t *pid, char *const argv[], char *const envp[],
                       const char *cwd, int input, int out_write,
                       int err_write) {
    int error;
    char *program = find_program(argv[0], cwd, &error);
    if (program == NULL) return error;
    int report[2];
    error = make_pipe(report);
    if (error != 0) {
        free(program);
        return error;
    }
    sigset_t none;
    sigemptyset(&none);

    pid_t child = fork();
    if (child == -1) {
        int reason = errno;
        free(program);
        close(report[0]);
        close(report[1]);
        return reason;
    }
    if (child == 0) {
        /* Only functions that are safe in a signal handler from here on. */
        setsid();
        sigprocmask(SIG_SETMASK, &none, NULL);
        for (int number = 1; number < NSIG; number++) {
            if (number != SIGKILL && number != SIGSTOP) signal(number, SIG_DFL);
        }
        int in = input >= 0 ? input : open("/dev/null", O_RDONLY);
        if (in < 0 || dup2(in, 0) < 0 || dup2(out_write, 1) < 0 ||
            dup2(err_write, 2) < 0 || (cwd != NULL && chdir(cwd) != 0)) {
            int reason = errno;
            (void) !write(report[1], &reason, sizeof reason);
            _exit(127);
        }
        execve(program, argv, envp);
        int reason = errno;
        (void) !write(report[1], &reason, sizeof reason);
        _exit(127);
    }

    free(program);
    close(report[1]);
    int reason = 0;
    ssize_t count;
    do {
        count = read(report[0], &reason, sizeof reason);
    } while (count == -1 && errno == EINTR);
    close(report[0]);
    if (count == (ssize_t) sizeof reason) {
        int ignored;
        waitpid(child, &ignored, 0);
        return reason;
    }
    *pid = child;
    return 0;
}

/*
 * (spawn/spawn args env &opt input cwd)
 *
 * Standard input is /dev/null, or the stream or file `input`. The child runs
 * in the directory `cwd`, or in that of herd when it is nil. Standard output
 * and standard error are pipes. Return {:pid :out :err}.
 *
 * A directory that is not one raises an error. A program that cannot be
 * started is not an error: the result is {:status :message}, with the status
 * a shell would give, 127 for a program that is not there and 126 for one
 * that cannot be run, and a message as a shell would print it.
 */
static Janet cfun_spawn(int32_t argc, Janet *argv) {
    pid_t pid = 0;
    janet_arity(argc, 2, 4);
    JanetView args = janet_getindexed(argv, 0);
    if (args.len < 1) janet_panic("args must not be empty");
    JanetDictView env = janet_getdictionary(argv, 1);
    int input = -1;
    if (argc >= 3 && !janet_checktype(argv[2], JANET_NIL)) {
        if (!janet_checktype(argv[2], JANET_ABSTRACT) ||
            (input = input_descriptor(argv[2])) < 0) {
            janet_panic("input must be a stream or a file");
        }
    }
    const char *cwd = NULL;
    if (argc == 4 && !janet_checktype(argv[3], JANET_NIL)) {
        cwd = janet_getcstring(argv, 3);
        /* Said here, with the name of the directory, since the error of a
         * failed chdir in the child would name the program. */
        struct stat info;
        if (stat(cwd, &info) != 0) {
            janet_panicf("%s: %s", cwd, strerror(errno));
        }
        if (!S_ISDIR(info.st_mode)) {
            janet_panicf("%s: %s", cwd, strerror(ENOTDIR));
        }
    }

    char **child_argv = calloc((size_t) args.len + 1, sizeof(char *));
    if (child_argv == NULL) janet_panic("out of memory");
    for (int32_t i = 0; i < args.len; i++) {
        const char *text = janet_getcstring(args.items, i);
        child_argv[i] = strdup(text);
        if (child_argv[i] == NULL) {
            free_strings(child_argv);
            janet_panic("out of memory");
        }
    }
    char **envp = environment_from(env);

    int out[2], err[2];
    int pipe_error = make_pipe(out);
    if (pipe_error == 0) {
        pipe_error = make_pipe(err);
        if (pipe_error != 0) {
            close(out[0]);
            close(out[1]);
        }
    }
    if (pipe_error != 0) {
        free_strings(child_argv);
        free_strings(envp);
        janet_panicf("pipe: %s", strerror(pipe_error));
    }

    int status = start_child(&pid, child_argv, envp, cwd, input, out[1], err[1]);

    close(out[1]);
    close(err[1]);
    /* Our ends must not block: the event loop reads both pipes in turn, and a
     * blocking read of one would stop the other from being drained. The ends
     * of the child are other open files, so they stay as they are. */
    fcntl(out[0], F_SETFL, fcntl(out[0], F_GETFL) | O_NONBLOCK);
    fcntl(err[0], F_SETFL, fcntl(err[0], F_GETFL) | O_NONBLOCK);
    char *name = child_argv[0] ? strdup(child_argv[0]) : NULL;
    free_strings(child_argv);
    free_strings(envp);

    if (status != 0) {
        close(out[0]);
        close(err[0]);
        char message[512];
        snprintf(message, sizeof message, "%s: %s\n", name ? name : "",
                 strerror(status));
        free(name);
        JanetTable *failure = janet_table(2);
        int missing = status == ENOENT || status == ENOTDIR;
        janet_table_put(failure, janet_ckeywordv("status"),
                        janet_wrap_integer(missing ? 127 : 126));
        janet_table_put(failure, janet_ckeywordv("message"),
                        janet_cstringv(message));
        return janet_wrap_table(failure);
    }
    free(name);

    JanetTable *result = janet_table(3);
    janet_table_put(result, janet_ckeywordv("pid"), janet_wrap_integer((int32_t) pid));
    janet_table_put(result, janet_ckeywordv("out"),
                    janet_wrap_abstract(janet_stream(out[0], JANET_STREAM_READABLE, NULL)));
    janet_table_put(result, janet_ckeywordv("err"),
                    janet_wrap_abstract(janet_stream(err[0], JANET_STREAM_READABLE, NULL)));
    return janet_wrap_table(result);
}

/* Runs in a thread of the pool, so the event loop goes on meanwhile. The
 * numbers are those of a POSIX shell, as os/proc-wait gives them. */
static JanetEVGenericMessage wait_in_thread(JanetEVGenericMessage message) {
    pid_t pid = (pid_t) message.argi;
    int status = 0;
    pid_t result;
    do {
        result = waitpid(pid, &status, 0);
    } while (result == -1 && errno == EINTR);
    int code;
    if (result == -1) {
        code = -1;
    } else if (WIFEXITED(status)) {
        code = WEXITSTATUS(status);
    } else if (WIFSIGNALED(status)) {
        code = WTERMSIG(status) + 128;
    } else if (WIFSTOPPED(status)) {
        code = WSTOPSIG(status) + 128;
    } else {
        code = -1;
    }
    message.tag = JANET_EV_TCTAG_INTEGER;
    message.argi = code;
    return message;
}

/*
 * (spawn/wait pid)
 *
 * Suspend the fiber until the child ends, and return its exit code, or 128
 * plus the number of the signal that ended it.
 */
static Janet cfun_wait(int32_t argc, Janet *argv) {
    janet_fixarity(argc, 1);
    int32_t pid = janet_getinteger(argv, 0);
    janet_ev_threaded_await(wait_in_thread, 0, pid, NULL);
}

/*
 * (spawn/kill pid signal)
 *
 * Send the signal, a number, to the whole process group of the child. Return
 * true when it was sent, and false when the group is already gone.
 */
static Janet cfun_kill(int32_t argc, Janet *argv) {
    janet_fixarity(argc, 2);
    int32_t pid = janet_getinteger(argv, 0);
    int32_t signal_number = janet_getinteger(argv, 1);
    if (pid <= 1) janet_panic("pid must name a child");
    return janet_wrap_boolean(kill(-(pid_t) pid, signal_number) == 0);
}

static const JanetReg cfuns[] = {
    {"spawn", cfun_spawn,
     "(spawn/spawn args env &opt input cwd)\n\n"
     "Start args, found through PATH, in a session of its own with exactly the "
     "environment env, in the directory cwd when given. Its input is /dev/null "
     "unless input is a stream or a file. Return {:pid :out :err}: streams to "
     "read its output and errors, or {:status :message} when the program "
     "cannot be started."},
    {"wait", cfun_wait,
     "(spawn/wait pid)\n\n"
     "Wait for the child and return its exit code, or 128 plus the signal."},
    {"kill", cfun_kill,
     "(spawn/kill pid signal)\n\n"
     "Send signal to the process group of the child."},
    {NULL, NULL, NULL}
};

JANET_MODULE_ENTRY(JanetTable *env) {
    janet_cfuns(env, "spawn", cfuns);
}
