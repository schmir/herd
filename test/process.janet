# Tests for running a subprocess and collecting what it did.
(use spork/test)
(import ../src/process)

(start-suite "process")

(defn test-a-child-reads-no-input-by-default
  "A child that nobody gave input to finds nothing to read, rather than the terminal."
  []
  (def result (process/capture ["cat"] :p))
  (assert (= "" (string (result :out))) "cat reads an empty standard input")
  (assert (zero? (result :status))))

(defn test-a-child-reads-what-it-is-given
  "An input the caller names is the one the child reads."
  []
  (with [input (file/temp)]
    (file/write input "given")
    (file/flush input)
    (file/seek input :set 0)
    (def result (process/capture ["cat"] :p {:in input}))
    (assert (= "given" (string (result :out))))))

(defn test-no-descriptor-outlives-a-capture
  "Neither the default input nor one the caller names leaves a descriptor open."
  []
  (def open-descriptors (fn [] (length (os/dir "/dev/fd"))))
  (def interval (gcinterval))
  (defer (do (gcsetinterval interval) (gccollect))
    # Held off, since the collector closes what it reclaims and would hide a leak.
    (gcsetinterval 0x7FFFFFFF)
    (gccollect)
    (with [input (file/open "/dev/null" :r)]
      (def before (open-descriptors))
      (for _ 0 20 (process/capture ["true"] :p))
      (for _ 0 20 (process/capture ["true"] :p {:in input}))
      (assert (<= (open-descriptors) (+ before 2))
              "forty captures leave no descriptor behind"))))

(defn child-environment
  "What the child sees of the prompting variables, with `env` handed to capture."
  [&opt env]
  (def script `echo "$GIT_TERMINAL_PROMPT $SSH_ASKPASS $SSH_ASKPASS_REQUIRE"`)
  (string/trim (string ((process/capture ["sh" "-c" script] :p env) :out))))

(defn test-a-child-is-told-not-to-prompt
  ``A child is told to fail rather than ask on the terminal, unless the user has
  said how prompting should work, and the rest of the environment still reaches it.``
  []
  (def names ["GIT_TERMINAL_PROMPT" "SSH_ASKPASS" "SSH_ASKPASS_REQUIRE"])
  (def saved (map os/getenv names))
  (defer (map os/setenv names saved)
    (each name names (os/setenv name nil))
    (assert (= "0 false force" (child-environment))
            "git and ssh are told not to prompt")
    (os/setenv "SSH_ASKPASS" "my-askpass")
    (assert (= "0 my-askpass force" (child-environment))
            "an askpass program the user set is kept, and is what ssh asks")
    (os/setenv "SSH_ASKPASS_REQUIRE" "never")
    (assert (= "0 my-askpass never" (child-environment))
            "a user's own answer about askpass is kept")
    (assert (= "1 my-askpass never" (child-environment {"GIT_TERMINAL_PROMPT" "1"}))
            "what the caller gives wins over both"))
  (os/setenv "HERD_TEST_INHERITED" "kept")
  (defer (os/setenv "HERD_TEST_INHERITED" nil)
    (assert (= "kept\n"
               (string ((process/capture ["sh" "-c" `echo "$HERD_TEST_INHERITED"`] :p) :out)))
            "herd's own environment is inherited")
    (assert (= "\n"
               (string ((process/capture ["sh" "-c" `echo "$HERD_TEST_INHERITED"`] :p
                                         {"HERD_TEST_INHERITED" false})
                         :out)))
            "a variable that is false is removed")))

(defn test-a-child-has-a-session-of-its-own
  "A child leads its own process group, and has no controlling terminal."
  []
  (def result
    (process/capture ["sh" "-c" "ps -o pgid= -p $$; ps -o tty= -p $$; echo $$"] :p))
  (def [pgid tty pid]
    (map |(string/trim $) (string/split "\n" (string/trim (string (result :out))))))
  (assert (= pgid pid) "the child leads its process group")
  (assert (string/has-prefix? "?" tty) "the child has no controlling terminal"))

(defn test-a-child-gets-no-terminal
  "Opening the terminal fails at once, so a question cannot wait behind the display."
  []
  (def result (process/capture ["sh" "-c" "exec 3</dev/tty"] :p))
  (assert (not (zero? (result :status))) "/dev/tty cannot be opened"))

(defn test-interrupt-reaches-what-a-child-started
  "An interrupt reaches the program a child started, not only the child."
  []
  (def finished @[])
  (ev/spawn
    (def result (process/capture ["sh" "-c" "sleep 30; echo unreachable"] :p))
    (array/push finished (result :status)))
  (ev/sleep 0.3)
  (process/interrupt-all)
  (ev/sleep 0.5)
  (assert (deep= @[130] finished) "the run ends after the interrupt"))

(defn test-a-child-runs-in-the-directory-it-is-given
  "The child starts in `:cwd`, and a program named with a slash is found there."
  []
  (def dir (string (os/realpath (or (os/getenv "TMPDIR") "/tmp")) "/herd-cwd-test-" (os/getpid)))
  (os/mkdir dir)
  (defer (do (os/rm (string dir "/tool")) (os/rmdir dir))
    (spit (string dir "/tool") "#!/bin/sh\necho tool-here\n")
    (os/chmod (string dir "/tool") 8r755)
    (assert (= dir (string/trim (string ((process/capture ["pwd" "-P"] :p {:cwd dir}) :out))))
            "the child runs in the directory")
    (assert (= "tool-here\n"
               (string ((process/capture ["./tool"] :p {:cwd dir}) :out)))
            "a relative program is found in that directory")
    (assert (= (os/cwd) (string/trim (string ((process/capture ["pwd" "-P"] :p) :out))))
            "without :cwd the child runs where herd does")
    (assert (= (os/cwd) (os/realpath (os/cwd))) "herd itself did not move")))

(defn test-a-directory-that-is-not-one-is-an-error
  "The error names the directory."
  []
  (def err (try (process/capture ["true"] :p {:cwd "/no/such/directory"}) ([e] e)))
  (assert (and (string? err) (string/find "/no/such/directory" err))
          "a missing directory raises an error that names it")
  (def err2 (try (process/capture ["true"] :p {:cwd "/etc/passwd"}) ([e] e)))
  (assert (and (string? err2) (string/find "/etc/passwd" err2))
          "a file raises an error that names it"))

(defn test-a-program-that-cannot-start-gives-a-shell-status
  "Status 127 for a program that is not there, 126 for one that cannot be run."
  []
  (def missing (process/capture ["herd-no-such-program-xyz"] :p))
  (assert (= 127 (missing :status)) "a missing program gives 127")
  (assert (string/find "herd-no-such-program-xyz" (string (missing :err)))
          "the message names the program")
  (def forbidden (process/capture ["/etc/passwd"] :p))
  (assert (= 126 (forbidden :status)) "a file that cannot be run gives 126"))

(defn test-relative-path-entries-mean-the-directory-of-the-child
  "A relative entry of PATH is below `:cwd`, and a file that cannot be run gives 126."
  []
  (def dir (string (os/realpath (or (os/getenv "TMPDIR") "/tmp")) "/herd-path-test-" (os/getpid)))
  (def path (os/getenv "PATH"))
  (os/mkdir dir)
  (os/mkdir (string dir "/bin"))
  (defer (do (os/setenv "PATH" path)
           (each file ["/tool" "/bin/tool2" "/plain" "/no-shebang"] (os/rm (string dir file)))
           (os/rmdir (string dir "/bin"))
           (os/rmdir dir))
    (spit (string dir "/tool") "#!/bin/sh\necho dot\n")
    (spit (string dir "/bin/tool2") "#!/bin/sh\necho bin\n")
    (spit (string dir "/no-shebang") "echo ran\n")
    (spit (string dir "/plain") "not a program\n")
    (os/chmod (string dir "/tool") 8r755)
    (os/chmod (string dir "/bin/tool2") 8r755)
    (os/chmod (string dir "/no-shebang") 8r755)
    (os/chmod (string dir "/plain") 8r644)
    (os/setenv "PATH" (string "bin:." ":" path))
    (assert (= "bin\n" (string ((process/capture ["tool2"] :p {:cwd dir}) :out)))
            "a relative entry is searched below the directory of the child")
    (def script (process/capture ["./no-shebang"] :p {:cwd dir}))
    (assert (= 126 (script :status)) "a script without a shebang gives 126")
    (assert (= "dot\n" (string ((process/capture ["tool"] :p {:cwd dir}) :out)))
            "so is the entry ., and the next entry is tried")
    (os/setenv "PATH" (string ":" path))
    (assert (= "dot\n" (string ((process/capture ["tool"] :p {:cwd dir}) :out)))
            "an empty entry means the directory of the child")
    (os/setenv "PATH" (string dir ":" path))
    (def refused (process/capture ["plain"] :p))
    (assert (= 126 (refused :status))
            "a file that is there but cannot be run gives 126, not 127")))

(test-relative-path-entries-mean-the-directory-of-the-child)
(test-a-child-runs-in-the-directory-it-is-given)
(test-a-directory-that-is-not-one-is-an-error)
(test-a-program-that-cannot-start-gives-a-shell-status)
(test-a-child-has-a-session-of-its-own)
(test-a-child-gets-no-terminal)
(test-interrupt-reaches-what-a-child-started)
(test-a-child-reads-no-input-by-default)
(test-a-child-is-told-not-to-prompt)
(test-a-child-reads-what-it-is-given)
(test-no-descriptor-outlives-a-capture)

(defn test-shell-argv
  "A command follows the shell vector, with its program as $0 and the arguments after."
  []
  (assert (deep= ["sh" "-c" "true" "sh"] (process/shell-argv "true" []))
          "sh -c is the default shell")
  (assert (deep= ["bash" "-e" "-c" `echo "$@"` "bash" "a b"]
                 (process/shell-argv `echo "$@"` ["a b"] ["bash" "-e" "-c"]))
          "a configured shell takes the command, its name as $0, then the arguments")
  (assert (= "bash\n"
             (string ((process/capture (process/shell-argv `echo "$0"` [] ["bash" "-c"]) :p) :out)))
          "the command runs in the configured shell"))

(test-shell-argv)

(end-suite)
