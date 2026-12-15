; Showing what herd printed through a pager on a terminal.
(ns herd.pager
  (:require [clozy.signal :as signal]
            [herd.process :as process]))

(defn- wait-exit [pid]
  (loop [delay 1]
    (let [status (os/wait-pid pid)]
      (if (nil? status)
        (do (sleep delay) (recur (min 50 (* 2 delay))))
        status))))

(defn page
  "Show `text` through the `pager` command, run by `shell`, when it is
  colored for a terminal, unless the pager is false. Without a pager, or
  when it cannot be started or found, the text is printed.

  The pager runs in a session of its own, as every child of herd does, so it
  has no controlling terminal: less then reads the keys from its standard
  error, which is the terminal. An interrupt typed in the pager reaches herd,
  so from then on herd ignores SIGINT, and SIGPIPE too, since the reader may
  quit before the end."
  [text color? pager shell]
  (let [child (when (and pager color? (not (empty? text)))
                (try (os/spawn (process/shell-argv pager [] shell)
                               {:in :pipe :out :inherit :err :inherit})
                     (catch e nil)))]
    (if child
      (do
        (signal/ignore-signal :int)
        (signal/ignore-signal :pipe)
        (let [fd (:in child)]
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
        ; The shell exits 127 for a pager it cannot find and 126 for one it
        ; cannot run. The pager did not show the text then.
        (when (#{126 127} (wait-exit (:pid child)))
          (print text)
          (flush)))
      (do (print text) (flush)))))
