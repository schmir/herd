; Running a subprocess and collecting what it did.
(ns herd.process
  (:require [herd.util :as u]))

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

(defn- drain
  "Read the descriptor `fd` to the end and return the text."
  [fd]
  (loop [chunks []]
    (let [r (os/read-fd fd)]
      (cond
        (nil? r)
          (string/join chunks)
        (= r :again)
          (do (wait-fd fd 1) (recur chunks))
        :else
          (recur (conj chunks r))))))

(defn- feed
  "Write `text` to the pipe `fd` and close it. A reader that stops early is
  not an error."
  [fd text]
  (loop [offset 0]
    (let [r (os/write-fd fd text offset)]
      (cond
        (= r :again)
          (do (wait-fd fd 2) (recur offset))
        (int? r)
          (recur r)
        :else
          nil)))
  (os/close-fd fd))

(defn- wait-exit
  "Wait for the child `pid` to end and return its status."
  [pid]
  (loop [delay 1]
    (let [status (os/wait-pid pid)]
      (if (nil? status)
        (do (sleep delay) (recur (min 20 (* 2 delay))))
        status))))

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
       (let [kind (u/stat-type cwd)]
         (cond
           (nil? kind)
             (u/fail cwd ": No such file or directory")
           (not= :directory kind)
             (u/fail cwd ": Not a directory"))))
     (let [child (try
                   (os/spawn (vec args)
                             {:env child-env
                              :cwd cwd
                              :in (if (string? input) :pipe nil)})
                   (catch e {:failed e}))]
       (if (:failed child)
         (start-failure (first args) (:failed child))
         (let [pid (:pid child)
               out-chan (chan 1)
               err-chan (chan 1)]
           (swap! running conj pid)
           (try
             (when (string? input) (spawn (fn [] (feed (:in child) input))))
             (spawn (fn [] (put! out-chan (drain (:out child)))))
             (spawn (fn [] (put! err-chan (drain (:err child)))))
             (let [out (take! out-chan)
                   err (take! err-chan)]
               {:status (wait-exit pid) :out out :err err})
             (finally
              (swap! running disj pid)
              (os/close-fd (:out child))
              (os/close-fd (:err child))))))))))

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
