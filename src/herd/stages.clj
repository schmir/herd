; The stages that narrow a selection by what a checkout holds: whether it has
; changes nobody committed, and whether the commands of the checkout filters
; succeed in it.
(ns herd.stages
  (:require [herd.parallel :as parallel]
            [herd.process :as process]
            [herd.run :as run]
            [herd.util :as u]
            [herd.vcs :as vcs]))

(defn repository-state
  "Say :dirty or :clean, or nil when no working copy is at the path of the
  repository. Raise when the VCS cannot say."
  [repository]
  (when-let [vcs-id (vcs/detect (:path repository))]
    (vcs/state vcs-id (:path repository))))

(defn keep-repositories
  "Keep the `repositories` for which `keep?` answers true, in their order.
  They are asked in parallel, and the call raises when any could not be
  answered. Return {:repositories :interrupted?}."
  [repositories keep? jobs]
  (let [kept (atom #{})
        result (parallel/for-each-repository
                repositories
                [[:kept "kept"] [:dropped "dropped"] [:failed "failed"]]
                (fn [repository report]
                  (if (keep? repository)
                    (do (swap! kept conj (:path repository)) :kept)
                    :dropped))
                ; A selection is a step towards the command, which has its
                ; own progress.
                {:jobs jobs :live? false})
        failed (get-in result [:counts :failed])]
    (when (pos? failed)
      (u/fail "cannot check " failed " repositories"))
    {:repositories (let [kept @kept]
                     (filterv (comp kept :path) repositories))
     :interrupted? (:interrupted? result)}))

(defn filter-by-state
  "Keep the `repositories` whose state is `state`, :dirty or :clean."
  [repositories state jobs]
  (keep-repositories repositories
                     (fn [repository] (= state (repository-state repository)))
                     jobs))

(defn- command-status
  "The exit status of the shell `command` run in the repository. Status 126
  and 127 mean that the shell could not run the command, so they raise."
  [repository command shell at arguments]
  (let [result (process/capture
                (process/shell-argv command (or arguments []) shell)
                {:environment (run/command-environment repository false at)
                 :cwd (:path repository)})]
    (when (#{126 127} (:status result))
      (u/fail "cannot run " (u/describe command) ": " (string/trim (:err result))))
    (:status result)))

(defn command-matches?
  "Whether the shell `command` exits 0 in the repository. A map holds a
  command for each VCS, by :sh-git and :sh-jj. A repository with no working
  copy never matches."
  [repository command shell at arguments]
  (when-let [vcs-id (vcs/detect (:path repository))]
    (let [selected (if (map? command) (get command (vcs/filter-key vcs-id)) command)]
      (and selected (zero? (command-status repository selected shell at arguments))))))

(defn- step-matches?
  "Whether the repository passes the checkout filter step `step`."
  [repository step shell at]
  (let [holds? (fn [] (command-matches? repository (:command step) shell at (:arguments step)))]
    (if (:exclude? step)
      (and (vcs/detect (:path repository)) (not (holds?)))
      (holds?))))

(defn filter-by-commands
  "Keep the `repositories` that pass every one of the checkout filter
  `steps`, in their order. A step is not run once an earlier one failed."
  [repositories steps jobs shell at]
  (keep-repositories repositories
                     (fn [repository]
                       (every? (fn [step] (step-matches? repository step shell at)) steps))
                     jobs))
