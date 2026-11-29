# The stages that narrow a selection by what a checkout holds: whether it has
# changes nobody has committed, and whether the checkout filters' commands
# succeed in it.

(import ./vcs)
(import ./parallel)
(import ./process)
(import ./run)

(defn repository-state
  ``Say whether the repository has changes: :dirty or :clean, or nil when no
  working copy is checked out at its path. Raise when the VCS cannot say.``
  [repository]
  (when-let [vcs-id (vcs/detect (repository :path))]
    (vcs/state vcs-id (repository :path))))

(defn keep-repositories
  ``Keep the `repositories` for which `keep?` answers true, in their order.
  They are asked in parallel, and the call raises when any could not be
  answered, since a command run on a selection that is missing some
  repositories is worse than none. An interrupted run leaves the unasked
  repositories out, so the caller has to look at `:interrupted?` before acting
  on `:repositories`. Return `{:repositories :interrupted?}`.``
  [repositories keep? &opt jobs]
  (def kept @{})
  (def result
    (parallel/for-each-repository
      repositories
      [[:kept "kept"] [:dropped "dropped"] [:failed "failed"]]
      (fn [repository report]
        (cond
          (keep? repository) (do (put kept (repository :path) true) :kept)
          :dropped))
      jobs
      # A selection is a step towards the command, which has its own progress.
      false))
  (def failed ((result :counts) :failed))
  (when (pos? failed)
    (error (string "cannot check " failed " repositories")))
  {:repositories (filter (fn [repository] (get kept (repository :path)))
                         repositories)
   :interrupted? (result :interrupted?)})

(defn filter-by-state
  ``Keep the `repositories` whose state is `state`, :dirty or :clean. A
  repository with no working copy is neither.``
  [repositories state &opt jobs]
  (keep-repositories repositories
                     (fn [repository] (= state (repository-state repository)))
                     jobs))

(defn- command-status
  ``The exit status of the shell `command` run in the repository. Status 126
  and 127 mean the shell could not run the command, which is a mistake rather
  than a repository that does not match, so they raise. The command runs in
  `shell`, as process/shell-argv takes it, and in the environment
  run/command-environment gives a command, with `at` the location the
  repositories were selected from. Words in `arguments` are the positional
  parameters of the command. Its output is discarded, so it is asked not to
  color.``
  [repository command shell at arguments]
  (let [result (process/capture
                 (process/shell-argv command (or arguments []) shell)
                 :p
                 (merge (run/command-environment repository false at)
                        {:cwd (repository :path)}))]
    (when (index-of (result :status) [126 127])
      (error (string "cannot run " (describe command) ": "
                     (string/trim (string (result :err))))))
    (result :status)))

(defn command-matches?
  ``Whether the shell `command` exits 0 in the repository, as command-status
  runs it. A `command` that is a dictionary holds a command for each VCS, by
  :sh-git and :sh-jj; a repository whose VCS has none does not match. A
  repository with no working copy never matches, and the command is not run
  there.``
  [repository command &opt shell at arguments]
  (when-let [vcs-id (vcs/detect (repository :path))]
    (def selected (if (dictionary? command) (get command (vcs/filter-key vcs-id)) command))
    (and selected (zero? (command-status repository selected shell at arguments)))))

(defn- step-holds?
  "Whether the step passes the repository as written, leaving `:exclude?` aside."
  [repository step shell at]
  (command-matches? repository (step :command) shell at (step :arguments)))

(defn- step-matches?
  ``Whether the repository passes the checkout filter step `step`. Its
  `:command` must exit 0, or must not when the step has `:exclude?`. Status
  126 and 127 raise for both, and a repository with no working copy passes
  neither.``
  [repository step shell at]
  (if (step :exclude?)
    (and (vcs/detect (repository :path))
         (not (step-holds? repository step shell at)))
    (step-holds? repository step shell at)))

(defn filter-by-commands
  ``Keep the `repositories` that pass every one of the checkout filter
  `steps`, in their order. The shell command in `:command` of a step must
  exit 0, or must not when the step has `:exclude?`. A step is not run once an
  earlier one has failed. They run in `shell`, as process/shell-argv takes
  it, and are told `at`, the location the repositories were selected from.``
  [repositories steps &opt jobs shell at]
  (keep-repositories repositories
                     (fn [repository]
                       (all (fn [step] (step-matches? repository step shell at))
                            steps))
                     jobs))
