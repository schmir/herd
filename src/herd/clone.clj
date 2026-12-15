; Checking out the repositories that are not checked out yet.
(ns herd.clone
  (:require [babashka.fs :as fs]
            [herd.checkout :as checkout]
            [herd.parallel :as parallel]
            [herd.process :as process]
            [herd.run :as run]
            [herd.util :as u]
            [herd.vcs :as vcs]))

(defn staging-path
  "Where a clone of `target` is written before it is moved into place: a
  hidden sibling, so the move stays on one file system."
  [target]
  (u/join (u/dirname target) (str ".herd-clone-" (u/basename target))))

(defn- clone-into-place
  "Run the clone command for a staging path beside `path`, and move the
  result to `path` once the VCS succeeds, so `path` only ever holds a
  finished clone. A failed move is a nonzero status."
  [make-clone-command path]
  ; A link to an empty directory is filled through, and the link is kept.
  (let [target (if (= :link (u/lstat-type path)) (os/realpath path) path)
        staging (staging-path target)]
    ; What a crashed clone left behind, which the VCS would refuse.
    (os/rm-rf staging)
    (let [result (process/capture (make-clone-command staging))]
      (if (zero? (:status result))
        (try
          ; rename replaces an empty directory at target.
          (os/rename staging target)
          result
          (catch e
            (os/rm-rf staging)
            (assoc result :status 1 :err (u/message e))))
        (do (os/rm-rf staging)
            result)))))

(defn clone-repository
  "Clone a repository unless it is checked out already, or something that is
  not a repository is in its way. Return :present, :blocked, :cloned or
  :failed."
  [executable report url path vcs-id show-output color?]
  (let [show-output (run/require-show-output (or show-output run/default-show-output))
        repository {:path path}]
    (case (checkout/checkout-status repository)
      :ok :present
      :blocked (do (run/report-failure repository
                                       "holds something that is not a repository"
                                       report
                                       show-output
                                       color?)
                   :blocked)
      (try
        (let [result (clone-into-place
                      (fn [staging]
                        (vcs/clone-command (or vcs-id vcs/default-id) executable url staging))
                      path)]
          (run/report-result repository result report show-output color?)
          (if (zero? (:status result)) :cloned :failed))
        (catch e
          (run/report-failure repository (u/message e) report show-output color?)
          :failed)))))

(defn clone-repositories
  "Clone repositories with their VCS, `jobs` at a time. What happened to each
  is reported on stdout, as herd run reports a command. Return what
  parallel/for-each-repository does."
  [repositories jobs show-output color?]
  (let [show-output (run/require-show-output (or show-output run/default-show-output))
        executables (into {} (map (fn [n] [(vcs/parse n) (fs/which n)])) (vcs/names))
        ; Lines that name clones stay together, and a block stands apart.
        last-kind (atom nil)
        report-spaced (fn [kind report & parts]
                        (when (and @last-kind (or (= kind :block) (= @last-kind :block)))
                          (report ""))
                        (reset! last-kind kind)
                        (apply report parts))]
    (parallel/for-each-repository
     repositories
     [[:cloned "cloned"]
      [:present "already checked out"]
      [:blocked "blocked"]
      [:failed "failed"]]
     (fn [repository report]
       (let [report-block (fn [& parts] (apply report-spaced :block report parts))
             vcs-id (get repository :vcs vcs/default-id)
             executable (get executables vcs-id)]
         ; Only a clone needs the VCS.
         (if (or executable (not= :missing (checkout/checkout-status repository)))
           (let [outcome (clone-repository executable
                                           report-block
                                           (:clone-url repository)
                                           (:path repository)
                                           vcs-id
                                           show-output
                                           color?)]
             (when (and (= :cloned outcome) (= "on-failure" show-output))
               (report-spaced :line report "Clone complete: " (:path repository)))
             outcome)
           (do (run/report-failure repository
                                   (str (vcs/vcs-name vcs-id) " was not found on PATH")
                                   report-block
                                   show-output
                                   color?)
               :failed))))
     {:jobs jobs :output :stdout})))
