; The stages that narrow a selection by what a checkout holds: whether it has
; changes nobody committed, and whether the commands of the checkout filters
; succeed in it.
(ns herd.stages
  (:require [clojure.string :as string]
            [herd.filter-protocols :as protocol]
            [herd.parallel :as parallel]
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

(defn state-filter
  "A checkout filter that keeps a repository whose working copy is in
  `state`, :dirty or :clean. A repository with no working copy is in neither.
  `doc` is the one line that completion shows."
  [state doc]
  (reify
   protocol/Filter
     (doc-text [_] doc)
     (summary [_] doc)
   protocol/CheckoutFilter
     (repository-keeper [_ name arguments context]
       (when (seq arguments)
         (u/fail "filter " (u/describe name) " takes no arguments"))
       (fn [repository] (= state (repository-state repository))))))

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

(defn shell-filter
  "A checkout filter that keeps a repository when the shell `command` exits 0
  in it. A map holds a command for each VCS, by :sh-git and :sh-jj. `doc` is
  the one line that completion shows, or nil."
  [command doc]
  (reify
   protocol/Filter
     (doc-text [_] doc)
     (summary [_]
       (or doc (if (string? command) command (or (:sh-jj command) (:sh-git command)))))
   protocol/CheckoutFilter
     (repository-keeper [_ name arguments context]
       (fn [repository]
         (command-matches? repository command (:shell context) (:at context) arguments)))))

(defn- step-matches?
  "Whether the repository passes the checkout filter step `step`, whose
  filter answers `keeps?`. With -x, a repository with no working copy is
  still dropped."
  [repository step keeps?]
  (if (:exclude? step)
    (and (vcs/detect (:path repository)) (not (keeps? repository)))
    (keeps? repository)))

(defn filter-by-steps
  "Keep the `repositories` that pass every one of the checkout filter
  `steps`, in their order. A step has its filter in :checkout-filter. A step
  is not run once an earlier one failed."
  [repositories steps jobs shell at]
  (let [context {:shell shell :at at}
        keepers (mapv (fn [step]
                        [step
                         (protocol/repository-keeper (:checkout-filter step)
                                                     (:name step)
                                                     (get step :arguments [])
                                                     context)])
                      steps)]
    (keep-repositories repositories
                       (fn [repository]
                         (every? (fn [[step keeps?]] (step-matches? repository step keeps?))
                                 keepers))
                       jobs)))
