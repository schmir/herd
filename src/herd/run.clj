; Running one command in each repository and reporting what it printed.
(ns herd.run
  (:require [babashka.fs :as fs]
            [clojure.data.json :as json]
            [clojure.string :as string]
            [herd.checkout :as checkout]
            [herd.location :as location]
            [herd.parallel :as parallel]
            [herd.process :as process]
            [herd.util :as u]
            [herd.vcs :as vcs]))

(def default-show-output
  "When to show command output, unless another default is set."
  "on-failure")

(def show-output-conditions
  "Valid conditions for showing command output."
  ["never" "on-failure" "on-success" "always"])

(def- show-output-condition-set (set show-output-conditions))

(defn require-show-output
  "Return `condition`, or raise an error when it is not a valid one."
  [condition]
  (when-not (show-output-condition-set condition)
    (u/fail "expected \"never\", \"on-failure\", \"on-success\", or \"always\""))
  condition)

(defn- shows-output? [show-output succeeded]
  (case show-output
    "never" false
    "on-failure" (not succeeded)
    "on-success" succeeded
    "always" true))

(def- stdout-gutter "| ")
(def- stderr-gutter "! ")
(def- succeeded-color "\u001b[32m")
(def- failed-color "\u001b[31m")
(def- gutter-color "\u001b[2m")

(defn- paint [text color color?]
  (if color? (str color text "\u001b[0m") text))

(defn heading
  "The heading line that names a result, its `mark` and `title` painted in
  `color` when `color?`. A dimmed rule runs from the mark to the title and
  on to the edge of a terminal `width` columns wide. A `note` sits near the
  right end of the rule. A title too long for the rule is left without one,
  and the note follows it in parentheses."
  ([mark title color color?] (heading mark title color color? nil nil))
  ([mark title color color? note] (heading mark title color color? note nil))
  ([mark title color color? note width]
   (let [lead "──"
         tail (if note (str " " note " " lead) "")
         ; Leave the last column free, as a full line wraps in some terminals.
         rule-width (- (or width (parallel/terminal-width))
                       (string/display-width (str mark " " lead " " title " " tail))
                       1)]
     (if (and color? (pos? rule-width))
       (str (paint mark color true)
            (paint (str " " lead " ") gutter-color true)
            (paint title color true)
            (paint (str " " (u/repeat-str "─" rule-width)) gutter-color true)
            (if note
              (str " " (paint note color true) (paint (str " " lead) gutter-color true))
              ""))
       (paint (str mark " " title (if note (str " (" note ")") ""))
              color
              color?)))))

(defn- indent-command-output
  "Prefix each output line with the gutter, dimmed when `color?`."
  [output gutter color?]
  (let [gutter (paint gutter gutter-color color?)]
    (string/join "\n"
                 (map (fn [line] (str gutter line))
                      (string/split (string/trimr output) "\n" -1)))))

(defn- format-command-result [repository status stdout stderr color?]
  (string/join
   "\n"
   (concat
    [(if (zero? status)
       (heading "✓" (:path repository) succeeded-color color?)
       (heading "✗" (:path repository) failed-color color? (str "exit " status)))]
    (if (pos? (count stdout)) [(indent-command-output stdout stdout-gutter color?)] [])
    (if (pos? (count stderr)) [(indent-command-output stderr stderr-gutter color?)] []))))

(defn with-arguments
  "The configured `command`, a string or VCS-specific commands, with each
  command string made an argument vector that runs it in `shell` and passes
  `arguments` on to it."
  [command arguments shell]
  (if (string? command)
    (process/shell-argv command arguments shell)
    (update-vals command (fn [selected] (process/shell-argv selected arguments shell)))))

(defn argv-for-repository
  "The process command selected for `repository`."
  [repository command]
  (cond
    (string? command)
      (process/shell-argv command [])
    (map? command)
      (if-let [vcs-id (vcs/detect (:path repository))]
        (let [key (vcs/command-key vcs-id)
              selected (get command key)]
          (cond
            (nil? selected)
              nil
            (string? selected)
              (process/shell-argv selected [])
            ; A custom command that was given arguments has an argument vector each.
            (sequential? selected)
              selected
            :else
              (u/fail "VCS-specific command needs a string " key)))
        (u/fail "repository has no .git or .jj metadata"))
    ; herd run passes an argument vector instead of a configured command.
    (sequential? command)
      command
    :else
      (u/fail "command must be a string, VCS-specific command, or argument vector")))

(def- field-name
  "The environment variable name part for the entry field `key`: upper case,
  each run of characters other than a letter or digit as one underscore, and
  none at the ends. The entries of a run share their keys, so each key is
  converted once."
  (memoize
   (fn [key]
     (-> (string/upper-case key)
         (string/replace #"[^A-Z0-9]+" "_")
         (u/trim-chars "_")))))

(defn- collect-fields
  "The scalar leaves of `value` by their key path, and the names that two
  paths give."
  [value prefix acc]
  (reduce (fn [{found :found clashed :clashed :as acc} [key field]]
            (let [part (field-name (str key))
                  field-name* (if prefix (str prefix "__" part) part)]
              (cond
                (empty? part)
                  acc
                (map? field)
                  (collect-fields field field-name* acc)
                ; A NUL ends an environment string. HERD_REPO_JSON keeps it whole.
                (and (string? field) (u/includes? field "\u0000"))
                  acc
                (or (string? field) (number? field) (boolean? field))
                  {:found (assoc found field-name* (str field))
                   :clashed (if (contains? found field-name*) (conj clashed field-name*) clashed)}
                :else
                  acc)))
          acc
          value))

(defn entry-field-variables
  "The environment variables that describe the fields of a repository list
  `entry`: HERD_FIELD_ and the upper-cased name of each field. A field inside
  an object adds the names of its keys, separated by two underscores. A name
  that two fields give is left out, and so are the fields that herd tells a
  command by other means."
  [entry]
  (let [own (dissoc entry "path" "clone_url" "vcs")
        {found :found clashed :clashed} (collect-fields own nil {:found {} :clashed #{}})]
    (into {}
          (keep (fn [[n v]] (when-not (clashed n) [(str "HERD_FIELD_" n) v])))
          found)))

(defn command-environment
  "The environment a command runs in: that of herd, plus HERD_COLOR,
  HERD_AT_PATH, HERD_REPO_ANCHOR, HERD_REPO_PATH, HERD_REPO_RELPATH,
  HERD_REPO_URL, HERD_REPO_VCS, HERD_REPO_JSON and the HERD_FIELD_ variables
  of the entry. HERD_FIELD_ variables that the environment of herd holds are
  left out, so that none describes another repository. The result is the
  whole environment, for the :environment of process/capture."
  [repository color? at]
  (let [resolved-at (location/resolved-path (or at (os/cwd)))
        environment (let [own (os/environ)]
                      (reduce dissoc own (filter (fn [n] (u/starts? n "HERD_FIELD_")) (keys own))))
        entry (get repository :entry {})
        finite? (fn finite? [x]
                  (cond
                    (float? x)
                      (not (or (infinite? x) (NaN? x)))
                    (map? x)
                      (every? finite? (vals x))
                    (sequential? x)
                      (every? finite? x)
                    :else
                      true))
        entry-json (try (if (finite? entry)
                          (json/write-str entry)
                          (u/fail "numbers must be finite"))
                        (catch e (u/fail "HERD_REPO_JSON cannot be written: " (u/message e))))]
    (merge environment
           (entry-field-variables entry)
           {"HERD_REPO_JSON" entry-json
            "HERD_COLOR" (if color? "always" "never")
            "HERD_AT_PATH" resolved-at
            "HERD_REPO_RELPATH" (let [rel (str (fs/relativize resolved-at
                                                              (location/resolved-path
                                                               (:path repository))))]
                                  (if (empty? rel) "." rel))
            "HERD_REPO_ANCHOR" (get-in repository [:anchors 0] "")
            "HERD_REPO_PATH" (get repository :anchored-path (:path repository))
            "HERD_REPO_URL" (get repository :clone-url "")
            "HERD_REPO_VCS" (if-let [vcs-id (vcs/detect (:path repository))]
                              (vcs/vcs-name vcs-id)
                              "")})))

(defn report-result
  "Report what `result` of process/capture did in `repository` through
  `report`, if `show-output` asks for it. A successful command that printed
  nothing has nothing to report."
  [repository result report show-output color?]
  (let [{status :status stdout :out stderr :err} result
        succeeded (zero? status)]
    (when (and (or (not succeeded) (pos? (+ (count stdout) (count stderr))))
               (shows-output? show-output succeeded))
      (report (format-command-result repository status stdout stderr color?)))))

(defn report-failure
  "Report through `report` that `repository` failed for the reason
  `reason`, with no exit status to show, if `show-output` shows failures."
  [repository reason report show-output color?]
  (when (shows-output? show-output false)
    (report (heading "✗" (:path repository) failed-color color?)
            "\n"
            (indent-command-output (str reason) stderr-gutter color?))))

(defn run-in-repository
  "Run and capture a command in a repository. `reserve`, when given, is
  called once the command is known to run here, right before it starts. `at`
  is the location the repositories were selected from."
  [repository command report show-output reserve color? at]
  (let [show-output (require-show-output (or show-output default-show-output))]
    (try
      ; A blocked path holds no working copy to run in.
      (if (= :ok (checkout/checkout-status repository))
        (if-let [selected (argv-for-repository repository command)]
          (do
            (when reserve (reserve))
            (let [result (process/capture selected
                                          {:environment (command-environment repository color? at)
                                           :cwd (:path repository)})]
              (report-result repository result report show-output color?)
              (if (zero? (:status result)) :succeeded :failed)))
          :no-command)
        :not-checked-out)
      (catch e
        (report-failure repository (u/message e) report show-output color?)
        :failed))))

(defn run-in-repositories
  "Run a command in parallel and return what parallel/for-each-repository
  does. With a `limit`, the run stops once the command has run in that many
  repositories. The results go to `output`, :stdout unless given."
  [repositories command {:keys [show-output jobs limit color? at output]}]
  (let [show-output (require-show-output (or show-output default-show-output))
        ; Keep each result a block of its own, in the order they complete.
        separator (atom false)
        ; A worker asks stop? before it claims a repository and reserves
        ; right before the command starts. Nothing in between yields.
        budget (atom limit)
        reserve (fn []
                  (when limit
                    (when-not (pos? @budget)
                      (u/fail "the run limit was used up before the command could start"))
                    (swap! budget dec)))
        stop? (fn [] (and limit (zero? @budget)))
        result (parallel/for-each-repository
                repositories
                [[:succeeded "succeeded"]
                 [:failed "failed"]
                 [:no-command "skipped"]
                 [:not-checked-out "not checked out"]]
                (fn [repository report]
                  (run-in-repository repository
                                     command
                                     (fn [& parts]
                                       (when @separator (report ""))
                                       (reset! separator true)
                                       (apply report parts))
                                     show-output
                                     reserve
                                     color?
                                     at))
                {:jobs jobs :stop? stop? :output (or output :stdout)})]
    (when (:stopped? result)
      (u/errln "Stopped after " limit " of " (count repositories) " repositories"))
    result))
