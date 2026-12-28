; Running a subprocess and collecting what it did.
(ns herd.process
  (:require [babashka.fs :as fs]
            [clozy.process :as process]
            [herd.util :as u]))

(def- no-prompts
  "The environment that makes Git and ssh fail rather than ask. Closing
  standard input does not stop them: they open the terminal itself."
  {"GIT_TERMINAL_PROMPT" "0"
   "SSH_ASKPASS" "false"
   "SSH_ASKPASS_REQUIRE" "force"})

(def- running
  "The pids of the children that capture started and that did not end. A
  child has a session of its own, so the interrupt of the terminal does not
  reach it, and herd passes it on."
  (atom #{}))

(defn interrupt-all
  "Send `signal`, SIGINT unless given, to each child that capture is
  running, and to what they started."
  ([] (interrupt-all 2))
  ([signal]
   (doseq [pid @running]
     (os/kill (- pid) signal))))

(defn- start-failure
  "The result a shell gives for a program it cannot start: status 127 or
  126, and the reason as the error output."
  [program e]
  (let [missing? (#{:FileNotFound :NotDir} (:error e))]
    {:status (if missing? 127 126)
     :out ""
     :err (str program
               ": "
               (case (:error e)
                 :FileNotFound "No such file or directory"
                 :NotDir "Not a directory"
                 :AccessDenied "Permission denied"
                 (u/message e))
               "\n")}))

(defn capture
  "Run `args` to completion and return what it did as {:status :out :err}.
  The program is found through PATH. `env` adds to the environment of herd,
  and a variable that is false removes it. Its :environment, :in and :cwd
  keys are not variables: :environment is the whole environment, in place of
  that of herd, :in is the text the child reads as standard input, and :cwd
  the directory it runs in, which raises an error when it is not one. A
  program that cannot be started gives the result a shell would, status 127
  or 126 and the reason as :err.

  The child runs in a session of its own, so a program that opens the
  terminal itself cannot ask a question behind the progress display. Unless
  `env` gives it :in, the child reads /dev/null. Both outputs are read while
  the child runs, so one that writes more than a pipe holds does not block."
  ([args] (capture args {}))
  ([args env]
   (let [input (:in env)
         cwd (:cwd env)
         base (merge no-prompts (or (:environment env) (os/environ)))
         added (dissoc env :environment :in :cwd)
         ; Most calls add nothing, and a rebuild of the map costs time per
         ; repository.
         child-env (if (empty? added)
                     base
                     (into {}
                           (remove (fn [[_ v]] (or (false? v) (nil? v))))
                           (merge base added)))]
     (when cwd
       (cond
         (not (fs/exists? cwd))
           (u/fail cwd ": No such file or directory")
         (not (fs/directory? cwd))
           (u/fail cwd ": Not a directory")))
     (let [opts {:env child-env
                 :cwd cwd
                 :in (when (string? input) input)}
           child (try
                   (process/start (vec args) opts)
                   (catch e {:failed e}))]
       (if (:failed child)
         (start-failure (first args) (:failed child))
         (let [pid (:pid child)]
           (swap! running conj pid)
           (try
             (process/collect child opts)
             (finally
              (swap! running disj pid)))))))))

(def default-shell
  "The argument vector a command string is run with, unless :shell in the
  settings names another."
  ["sh" "-c"])

(defn shell-argv
  "The argument vector that runs the shell `command` with `arguments` as its
  positional parameters. `shell` is the vector the command follows,
  default-shell unless given; its program is the $0 of the command."
  ([command arguments] (shell-argv command arguments nil))
  ([command arguments shell]
   (let [shell (or shell default-shell)]
     (vec (concat shell [command (first shell)] arguments)))))
