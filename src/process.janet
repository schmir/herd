# Running a subprocess and collecting what it did.

# By bare name, not `./access`: the module is found on the module path, in
# lib/, not beside this file.
(import access)
(import spawn)

(defn find-executable
  "Find an executable file by searching the process PATH."
  [name]
  (some (fn [directory]
          (unless (empty? directory)
            (def candidate (string directory "/" name))
            (def info (os/stat candidate))
            # A directory carrying x is one that can be entered, and access
            # says as much, so being a file is still asked separately.
            (when (and info
                       (= :file (info :mode))
                       (access/executable? candidate))
              candidate)))
        (string/split ":" (os/getenv "PATH" ""))))

(def- no-prompts
  ``The environment that makes Git and ssh fail rather than ask. Closing standard
  input does not stop them: they open the terminal itself, so a question nobody
  sees, such as whether to trust an unknown host, would wait forever. ssh then
  asks the SSH_ASKPASS program instead of the terminal, and takes `false`
  exiting nonzero as no answer.``
  {"GIT_TERMINAL_PROMPT" "0"
   "SSH_ASKPASS" "false"
   "SSH_ASKPASS_REQUIRE" "force"})

(def- running
  ``The pids of the children that capture started and has not finished. A child
  has a session of its own, so the interrupt of the terminal does not reach
  it, and herd passes it on.``
  @{})

(defn interrupt-all
  ``Send `signal`, a number that is SIGINT unless given, to each child that
  capture is running, and to what they started.``
  [&opt signal]
  (default signal 2)
  (each pid (keys running)
    (spawn/kill pid signal)))

(defn capture
  ``Run `args` to completion and return what it did as `{:status :out :err}`.
  The program is found through PATH. `env` adds to herd's environment rather
  than replacing it, and a variable that is false removes it. Its `:in` and
  `:cwd` keys are not variables: `:in` is a stream or file the child reads as
  standard input, and `:cwd` the directory it runs in, which raises an error
  when it is not one. A program that cannot be started gives the result a
  shell would, status 127 or 126 and the reason as `:err`. `flags` is not used,
  and callers keep passing it.

  The child runs in a session of its own (see src/spawn.c), so a program that
  opens the terminal itself cannot ask a question behind the progress display:
  it has no terminal to open. For the same reason a signal to its process
  group reaches what it started, and a signal from the terminal does not
  reach it. Unless `env` gives it an `:in`, the child reads /dev/null, since
  runs go on in parallel and a child sharing the terminal would interleave or
  hang the others. The child is told not to prompt too, unless the environment
  already says how Git or ssh should.

  Standard output and standard error are always pipes this reads. A child
  writing more than a pipe buffer holds would block forever on one nobody
  drains, so both are drained while it runs rather than after it exits. The
  pipes are closed on the way out; left to the garbage collector instead, a
  run over a few hundred repositories can hold open more descriptors than the
  process is allowed.``
  [args &opt flags env]
  (default env {})
  (def input (env :in))
  (def cwd (env :cwd))
  (def spawn-env (merge no-prompts (os/environ) env))
  (each key [:in :out :err :cwd] (put spawn-env key nil))
  (each key (filter (fn [key] (false? (spawn-env key))) (keys spawn-env))
    (put spawn-env key nil))
  (def child (spawn/spawn args spawn-env input cwd))
  (when (child :message)
    (break {:status (child :status) :out @"" :err (buffer (child :message))}))
  (put running (child :pid) true)
  (defer (do (put running (child :pid) nil)
           (:close (child :out))
           (:close (child :err)))
    (def stdout @"")
    (def stderr @"")
    (def status
      (try
        (get (ev/gather
               (:read (child :out) :all stdout)
               (:read (child :err) :all stderr)
               (spawn/wait (child :pid)))
             2)
        ([err fiber]
          (spawn/kill (child :pid) 9)
          (propagate err fiber))))
    {:status status :out stdout :err stderr}))

(def default-shell
  ``The argument vector a command string is run with, unless :shell in
  config.jdn names another.``
  ["sh" "-c"])

(defn shell-argv
  ``The argument vector that runs the shell `command` with `arguments` as its
  positional parameters, for the command to use as "$@", $1 and so on. They
  are never part of the shell's input. `shell` is the vector the command
  follows, `default-shell` unless given; its program is the command's $0.``
  [command arguments &opt shell]
  (default shell default-shell)
  [;shell command (first shell) ;arguments])
