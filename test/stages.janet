# Tests for the stages that narrow a selection by the checkouts' contents.
(use spork/test)
(import spork/path)
(import spork/sh)
(import ../src/stages)

(start-suite "stages")

(defn- exclude
  "A checkout filter step whose `command` must not exit 0."
  [command]
  {:command command :exclude? true})

(defn- steps
  "The checkout filter steps for `items`: a command, or a step that `exclude` made."
  [& items]
  (map (fn [item] (if (string? item) {:command item :exclude? false} item)) items))

(def dir (path/join (os/getenv "TMPDIR" "/tmp")
                    (string "herd-stages-test-" (os/getpid))))
(sh/rm dir)
(sh/create-dirs dir)

(defn- git
  "Run git in `directory`, failing the test when it fails."
  [directory & args]
  (def env (merge (os/environ)
                  @{"GIT_CONFIG_GLOBAL" "/dev/null"
                    "GIT_AUTHOR_NAME" "test" "GIT_AUTHOR_EMAIL" "t@example.com"
                    "GIT_COMMITTER_NAME" "test" "GIT_COMMITTER_EMAIL" "t@example.com"}))
  (assert (zero? (os/execute ["git" "-C" directory ;args] :pe env))
          (string "git " (string/join args " ") " succeeds")))

(defn- make-repository
  "Create a Git repository with one commit at `name` in the test directory."
  [name]
  (def path (path/join dir name))
  (sh/create-dirs path)
  (git path "init" "-q")
  (git path "commit" "-q" "--allow-empty" "-m" "init")
  {:path path})

(defn test-repository-state
  "A repository is clean, or dirty with a modified or an untracked file."
  []
  (def repository (make-repository "one"))
  (assert (= :clean (stages/repository-state repository)) "a new repository is clean")
  (spit (path/join (repository :path) "notes") "text")
  (assert (= :dirty (stages/repository-state repository)) "an untracked file is a change")
  (git (repository :path) "add" "notes")
  (git (repository :path) "commit" "-q" "-m" "notes")
  (assert (= :clean (stages/repository-state repository)) "committing cleans it")
  (spit (path/join (repository :path) "notes") "changed")
  (assert (= :dirty (stages/repository-state repository)) "a modified file is a change"))

(defn test-no-working-copy-has-no-state
  "A path with nothing to ask has no state."
  []
  (assert (nil? (stages/repository-state {:path (path/join dir "absent")}))
          "a missing path has none")
  (sh/create-dirs (path/join dir "empty"))
  (assert (nil? (stages/repository-state {:path (path/join dir "empty")}))
          "an empty directory has none"))

(defn test-filter-by-state
  "Repositories are kept in their order, and only those in the given state."
  []
  (def repositories (map make-repository ["a" "b" "c" "d"]))
  (spit (path/join ((repositories 1) :path) "x") "x")
  (spit (path/join ((repositories 3) :path) "x") "x")
  (def missing {:path (path/join dir "absent")})
  (def all [;repositories missing])
  (assert (deep= (map (fn [r] (r :path)) [(repositories 1) (repositories 3)])
                 (map (fn [r] (r :path)) ((stages/filter-by-state all :dirty) :repositories)))
          "dirty keeps the changed ones in order")
  (assert (deep= (map (fn [r] (r :path)) [(repositories 0) (repositories 2)])
                 (map (fn [r] (r :path)) ((stages/filter-by-state all :clean) :repositories)))
          "clean keeps the unchanged ones, and not the missing one")
  (assert (not ((stages/filter-by-state all :clean) :interrupted?))
          "a run nobody interrupted says so"))

(defn test-filter-by-state-raises-when-unreadable
  "A repository whose state cannot be read stops the selection."
  []
  (def broken (make-repository "broken"))
  (spit (path/join (broken :path) ".git" "HEAD") "garbage")
  (assert (try (do (stages/filter-by-state [broken] :dirty) false) ([_] true))
          "an unreadable repository raises"))

(defn test-command-matches
  "A command matches by its exit status, run inside the repository."
  []
  (def repository (make-repository "where"))
  (assert (stages/command-matches? repository "true") "exit 0 matches")
  (assert (not (stages/command-matches? repository "false")) "exit 1 does not")
  (assert (not (stages/command-matches? repository "test -f marker"))
          "the file is not there yet")
  (spit (path/join (repository :path) "marker") "")
  (assert (stages/command-matches? repository "test -f marker")
          "the command runs in the repository")
  (assert (stages/command-matches? repository {:sh-git "true" :sh-jj "false"})
          "a Git repository runs the command for Git")
  (assert (not (stages/command-matches? repository {:sh-git "false" :sh-jj "true"}))
          "and not the one for jj")
  (assert (not (stages/command-matches? repository {:sh-jj "true"}))
          "a repository whose VCS has no command does not match")
  (assert (not (stages/command-matches? {:path (path/join dir "absent")} "true"))
          "a missing path never matches, and runs nothing")
  (assert (try (do (stages/command-matches? repository "no-such-command-here") false)
            ([_] true))
          "a command the shell cannot find raises")
  (assert (stages/command-matches? repository `[[ "$0" == bash ]]` ["bash" "-c"])
          "the command runs in the shell it is given")
  (assert (stages/command-matches? repository `test "$1 $2" = "a b"` nil nil ["a" "b"])
          "arguments are the positional parameters of the command"))

(defn test-filter-by-commands
  "Every command must hold, and the order of the repositories is kept."
  []
  (def repositories (map make-repository ["w1" "w2" "w3"]))
  (spit (path/join ((repositories 0) :path) "a") "")
  (spit (path/join ((repositories 0) :path) "b") "")
  (spit (path/join ((repositories 2) :path) "a") "")
  (def paths (fn [rs] (map (fn [r] (r :path)) rs)))
  (assert (deep= (paths [(repositories 0) (repositories 2)])
                 (paths ((stages/filter-by-commands repositories (steps "test -f a")) :repositories)))
          "one command keeps those that pass it")
  (assert (deep= (paths [(repositories 0)])
                 (paths ((stages/filter-by-commands repositories (steps "test -f a" "test -f b")) :repositories)))
          "all commands must pass")
  (assert (deep= (paths [(repositories 1)])
                 (paths ((stages/filter-by-commands repositories (steps (exclude "test -f a"))) :repositories)))
          "an excluded command keeps those that fail it")
  (assert (deep= (paths [(repositories 2)])
                 (paths ((stages/filter-by-commands repositories (steps "test -f a" (exclude "test -f b")))
                          :repositories)))
          "excluded and plain commands combine")
  (def missing {:path (path/join dir "not-checked-out")})
  (assert (empty? ((stages/filter-by-commands [missing] (steps (exclude "false"))) :repositories))
          "a repository that is not checked out is not kept by an excluded command")
  (assert (try (do (stages/filter-by-commands repositories (steps (exclude "no-such-command-here"))) false)
            ([_] true))
          "a command the shell cannot run is still a mistake when excluded"))

(defn test-command-sees-the-command-environment
  "A checkout filter finds its repository described as a command does."
  []
  (def repository (merge (make-repository "described")
                         {:anchors [dir]
                          :anchored-path "described"
                          :clone-url "git@example.com:described.git"}))
  (assert (stages/command-matches? repository `test "$HERD_REPO_PATH" = described`)
          "the path beneath the anchor is there")
  (assert (stages/command-matches? repository (string `test "$HERD_REPO_ANCHOR" = "` dir `"`))
          "the anchor is there")
  (assert (stages/command-matches? repository `test "$HERD_REPO_URL" = git@example.com:described.git`)
          "the URL is there")
  (assert (stages/command-matches? repository `test "$HERD_REPO_VCS" = git`)
          "the VCS is there")
  (assert (stages/command-matches? repository `test "$HERD_COLOR" = never`)
          "what a filter prints is discarded, so it is asked not to color")
  (assert (stages/command-matches? repository `test "$HERD_REPO_RELPATH" = described` nil dir)
          "the relative path is from the location given")
  (assert (stages/command-matches? repository `test -n "$HERD_AT_PATH"` nil dir)
          "the location is there")
  (assert (deep= @[(repository :path)]
                 (map (fn [r] (r :path))
                      ((stages/filter-by-commands [repository]
                                                  (steps `test "$HERD_REPO_RELPATH" = described`)
                                                  nil nil dir) :repositories)))
          "the location reaches the commands of a stage"))

(test-command-matches)
(test-command-sees-the-command-environment)
(test-filter-by-commands)
(test-repository-state)
(test-no-working-copy-has-no-state)
(test-filter-by-state)
(test-filter-by-state-raises-when-unreadable)

(sh/rm dir)
(end-suite)
