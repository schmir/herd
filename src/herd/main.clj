; The herd command line: argument parsing and the subcommands.
(ns herd.main
  (:require [babashka.cli :as cli]
            [babashka.fs :as fs]
            [clojure.string :as string]
            [herd.arguments :as arguments]
            [herd.checkout :as checkout]
            [herd.clone :as clone]
            [herd.completions :as completions]
            [herd.config :as config]
            [herd.discover :as discover]
            [herd.named-filters :as named-filters]
            [herd.options :as options]
            [herd.pager :as pager]
            [herd.parallel :as parallel]
            [herd.run :as run]
            [herd.sample :as sample]
            [herd.selection :as selection]
            [herd.self-update :as self-update]
            [herd.survey :as survey]
            [herd.tree :as tree]
            [herd.util :as u]))

; The macros run at compile time, so the binary carries their results.
; Paths are relative to the directory where clozy runs.
(defmacro baked-version []
  (or (not-empty (getenv "HERD_VERSION")) "dev"))

(defmacro baked-file [path]
  (slurp path))

(def version
  "Version this build was made for, from HERD_VERSION at build time."
  (baked-version))

(def licenses
  "What herd --licenses prints: the license of herd, then the notices."
  (str "herd is licensed under the GNU General Public License, version 3 only\n"
       "(GPL-3.0-only). Its source code is at https://github.com/schmir/herd.\n\n"
       (baked-file "THIRD-PARTY-NOTICES")))

(defn- leave
  "End herd with the exit status `code`, once the output is written."
  [code]
  (flush)
  (exit code))

(defn- exit-on-error
  "What `attempt` returns, or print `prefix` and the error and exit 1."
  [prefix attempt]
  (try
    (attempt)
    (catch e
      (u/errln prefix (u/message e))
      (leave 1))))

(defn- parse-command-line
  "Parse `args`, whose first item is the command, against the declared
  `options`, and exit on a mistake. On --help, print the help, which ends
  with `footer` unless that is nil, and exit. `usage` is the usage line
  without the program name. With `positional?` the arguments after the
  options are kept in :args."
  [args {:keys [options defaults usage description footer positional?]}]
  (let [spec (arguments/spec options defaults)
        parsed (exit-on-error "usage error: "
                              (fn [] (arguments/parse (rest args) spec positional?)))]
    (when (get-in parsed [:opts :help])
      (print (arguments/help-text (str "herd " usage) description spec footer))
      (leave 0))
    parsed))

(defn- describe-filters [steps]
  (str (if (= 1 (count steps)) "filter " "filters ")
       (string/join " and "
                    (map (fn [step]
                           (str (if (:exclude? step) "not " "")
                                (u/describe (:name step))))
                         steps))))

(defn- exit-unconfigured [catalog]
  (u/errln "No repository lists in " (:directory catalog))
  (leave 0))

(defn- exit-no-config-directory []
  (u/errln "None of HERD_CONFIG, XDG_CONFIG_HOME and HOME is set, so there "
           "is no configuration directory to read")
  (leave 1))

(defn- sample-step
  "The filter step that --sample stands for, or nil without the option."
  [parsed]
  (when-let [text (:sample parsed)]
    (let [bounds (exit-on-error "Invalid --sample: " (fn [] (sample/parse text)))]
      (named-filters/step (str "sample:" (sample/format-sample bounds))))))

(defn- state-step
  "The filter step that --dirty or --clean stands for, or nil without either.
  The step says which option it is, for the messages."
  [parsed]
  (when (and (:dirty parsed) (:clean parsed))
    (u/errln "usage error: --dirty and --clean exclude each other")
    (leave 1))
  (cond
    (:dirty parsed)
      (assoc (named-filters/step "dirty") :flag "--dirty")
    (:clean parsed)
      (assoc (named-filters/step "clean") :flag "--clean")))

(defn- filter-steps
  "The filter steps: the one that --dirty or --clean stands for, the ones
  given with -f and -x in the order given, and the one that --sample stands
  for. The state comes first, as it costs the least to ask."
  [parsed]
  (concat (when-let [step (state-step parsed)] [step])
          (map (fn [[option value]] (named-filters/step value (= :exclude option)))
               (arguments/tagged-in-order parsed [:filter :exclude]))
          (when-let [step (sample-step parsed)] [step])))

(defn- resolve-filters [parsed repository-settings]
  (selection/resolve-filters (filter-steps parsed) repository-settings))

(defn- explain-empty
  "Say why `reason` says a selection is empty. With `quiet?` only the
  reasons that the disk search cannot change are said."
  [reason quiet?]
  (case (:kind reason)
    :emptied-by-state
    (u/errln "No repository is left of the " (:of reason)
             " selected by "
             (string/join " and " (:command-flags reason)))
    :emptied-by-filters
    (when-not quiet?
      (u/errln "No configured repository is left by "
               (if (empty? (:list-filters reason))
                 (str "the filters in " (:file-name reason))
                 (describe-filters (:list-filters reason)))))
    :no-anchor-contains-path
    (when-not quiet?
      (u/errln "No configuration anchor contains "
               (:at-path reason)
               "; use -a/--all-anchors to consider every anchor"))
    :none-beneath-path
    (when-not quiet?
      (u/errln "None of the configured repositories under the selected "
               "anchors are beneath "
               (:at-path reason)
               " or contain it"))
    nil))

(defn- exit-unless-complete
  "Leave with the interrupt exit code when `result` was interrupted, and with
  1 when `failed?`."
  [result failed?]
  (when (:interrupted? result)
    (leave parallel/interrupt-exit-code))
  (when failed?
    (leave 1)))

(defn- select-or-exit
  "Select the repositories that `opts` ask for, and report what stops the run
  or explains an empty selection."
  [opts repository-settings {:keys [unconfigured-ok? quiet?]}]
  (let [result (try
                 (selection/select opts repository-settings)
                 (catch e
                   (if-let [stage-error (:stage-error (ex-data e))]
                     (u/errln "Selection error: " stage-error)
                     (u/errln "Configuration error: " (u/message e)))
                   (leave 1)))
        _ (exit-unless-complete result false)
        reason (:reason result)]
    (case (:kind reason)
      :mistyped-filter
      ; A single word that no program on PATH answers to was most likely a
      ; filter name with a typo in it.
      (do (u/errln (u/describe (:value reason))
                   " is neither a configured filter nor a command"
                   (if (empty? (:known reason))
                     "; no filters are configured"
                     (str "; configured filters are "
                          (string/join ", " (map u/describe (:known reason))))))
          (leave 1))
      :no-config-directory (exit-no-config-directory)
      :unconfigured (when-not unconfigured-ok? (exit-unconfigured (:catalog result)))
      (explain-empty reason quiet?))
    result))

(defn- scan-integer
  "The integer that `text` writes, or nil."
  [text]
  (when (and (string? text) (re-matches #"[+-]?\d+" text))
    (parse-long text)))

(defn- parse-count [text]
  (let [parsed (scan-integer text)]
    (when-not (parallel/jobs? parsed)
      (u/fail "expected a positive integer no greater than " parallel/max-jobs))
    parsed))

(defn- parse-command
  "Parse `args` with the options that `command` declares, as
  parse-command-line does with `settings`. The help lists the filters that
  the command can name."
  [args command settings repository-settings]
  (let [registry (get repository-settings :filters {})
        names (filter (fn [n] (or (not= command "clone") (named-filters/list-filter? registry n)))
                      (named-filters/filter-names registry))]
    (parse-command-line
     args
     (merge settings
            {:options (options/for-command command)
             :defaults (merge {"at" (os/cwd)} (:defaults settings))
             :footer (named-filters/help-section registry names)}))))

(defn- jobs-from [parsed]
  (exit-on-error "Invalid --jobs: " (fn [] (parse-count (:jobs parsed)))))

(defn- limit-from [parsed]
  (when-let [text (:limit parsed)]
    (exit-on-error "Invalid --limit: " (fn [] (parse-count text)))))

(defn- selection-options [parsed]
  {:at-path (:at parsed)
   :all-anchors? (:all-anchors parsed)
   :filter-values (filter-steps parsed)})

(defn- paged-from-flags [parsed fallback]
  (when (and (:pager parsed) (:no-pager parsed))
    (u/errln "usage error: --pager and --no-pager exclude each other")
    (leave 1))
  (cond
    (:pager parsed)
      true
    (:no-pager parsed)
      false
    :else
      fallback))

(defn- color-output?
  "Whether to color what is printed to the descriptor `fd`, stdout unless
  given: on a terminal, unless NO_COLOR asks otherwise."
  ([] (color-output? 1))
  ([fd] (and (os/tty? fd) (empty? (or (getenv "NO_COLOR") "")))))

(defn- show-output-from [parsed]
  (exit-on-error "Invalid --show-output: "
                 (fn [] (run/require-show-output (:show-output parsed)))))

(defn clone-command [args repository-settings jobs]
  (let [parsed (:opts (parse-command args
                                     "clone"
                                     {:usage "clone [options]"
                                      :description
                                      "Check out the configured repositories beneath a path."
                                      :defaults {"jobs" (str (or jobs parallel/default-jobs))
                                                 "show-output" run/default-show-output}}
                                     repository-settings))
        show-output (show-output-from parsed)
        jobs (jobs-from parsed)
        steps (resolve-filters parsed repository-settings)]
    ; A shell command needs a checkout to run in, and clone makes them.
    (when-let [step (first (selection/checkout-steps steps))]
      (u/errln "usage error: clone can only use the list filters in :filters, "
               "and "
               (u/describe (:name step))
               " is not one")
      (leave 1))
    (let [repositories (:repositories
                        (select-or-exit (selection-options parsed) repository-settings {}))
          result (clone/clone-repositories repositories jobs show-output (color-output?))]
      (u/errln (:summary result))
      ; A blocked repository was asked for and is still not checked out.
      (exit-unless-complete result
                            (pos? (+ (get-in result [:counts :failed])
                                     (get-in result [:counts :blocked])))))))

(def- discovery-options [:max-depth :hidden :follow-links])

(defn- parse-max-depth [depth]
  (when (some? depth)
    (let [parsed (scan-integer depth)]
      (when-not (nat-int? parsed)
        (u/fail "expected a non-negative integer"))
      parsed)))

(defn- discover-extra
  "Discover repositories on disk from --at and return the ones that no
  repository list defines."
  [parsed repository-settings names configured]
  (let [max-depth (exit-on-error "Invalid --max-depth: "
                                 (fn [] (parse-max-depth (:max-depth parsed))))
        everything (if (empty? names)
                     configured
                     (get-in (select-or-exit {:catalog-only? true}
                                             repository-settings
                                             {:unconfigured-ok? true})
                             [:catalog :repositories]))
        root (survey/discover-root (:at parsed))
        ; A path that is not a directory has nothing beneath it to discover.
        discovered (if (fs/directory? root)
                     (discover/find-repositories root
                                                 {:max-depth max-depth
                                                  :hidden? (:hidden parsed)
                                                  :follow-links? (:follow-links parsed)})
                     [])]
    (survey/extra-repositories discovered everything)))

(defn- print-tree [lines color? pager shell]
  (pager/page (string/join (map (fn [line] (str line "\n")) lines)) color? pager shell))

(defn list-command [args repository-settings pager jobs]
  (let [parsed (:opts (parse-command args
                                     "list"
                                     {:usage "list [options]"
                                      :description
                                      "Print the configured repositories beneath a path."}
                                     repository-settings))]
    (when (and (:no-pager parsed) (not (:tree parsed)))
      (u/errln "usage error: --no-pager applies only with --tree")
      (leave 1))
    (let [picked? (or (:ok parsed) (:not-ok parsed) (:extra parsed))
          want-ok? (if picked? (:ok parsed) true)
          want-not-ok? (if picked? (:not-ok parsed) true)
          discover? (and picked? (:extra parsed))]
      (when-not discover?
        (when-let [option-name (first (filter (fn [n] (get parsed n)) discovery-options))]
          (u/errln "usage error: --" (name option-name)
                   " applies only when extra "
                   "repositories are listed, by --extra")
          (leave 1)))
      (let [show-configured? (or want-ok? want-not-ok?)
            result (select-or-exit
                    (merge (selection-options parsed)
                           {:jobs jobs
                            :catalog-only? (not show-configured?)})
                    repository-settings
                    {:unconfigured-ok? discover? :quiet? discover?})
            configured (get-in result [:catalog :repositories])
            configured-rows (keep (fn [repository]
                                    (let [status (checkout/checkout-status repository)]
                                      (when (if (= :ok status) want-ok? want-not-ok?)
                                        {:status (name status)
                                         :path (:path repository)
                                         :fields [(:path repository) (:clone-url repository)]})))
                                  (:repositories result))
            extra-rows (when discover?
                         (map (fn [repository]
                                {:status "extra"
                                 :path (:path repository)
                                 :fields [(:path repository)
                                          (or (survey/remote-url repository) "")]})
                              (discover-extra parsed
                                              repository-settings
                                              (selection/list-steps (:chosen result))
                                              configured)))
            rows (concat configured-rows extra-rows)]
        (if (:tree parsed)
          (let [color? (color-output?)]
            (print-tree (tree/render (tree/from-paths
                                      (map (fn [row] {:path (:path row) :status (:status row)})
                                           rows))
                                     color?)
                        color?
                        (when-not (:no-pager parsed) pager)
                        (get repository-settings :shell)))
          (doseq [row rows]
            (println (str (:status row) "\t" (string/join "\t" (:fields row))))))))))

(defn- run-selected
  "Run a command in the selected repositories and report its outcome. With
  `paged?`, the results are shown through the `pager` once the run is over,
  when they are colored for a terminal."
  [command parsed repository-settings pager paged?]
  (let [paged? (paged-from-flags parsed paged?)
        show-output (show-output-from parsed)
        jobs (jobs-from parsed)
        limit (limit-from parsed)
        repositories (:repositories
                      (select-or-exit (merge (selection-options parsed)
                                             {:jobs jobs})
                                      repository-settings
                                      {}))
        color? (color-output?)
        shell (get repository-settings :shell)
        ; A pager and the live progress block would both draw on the terminal.
        collected (when (and paged? pager color?) (atom ""))
        result (run/run-in-repositories repositories
                                        command
                                        {:show-output show-output
                                         :jobs jobs
                                         :limit limit
                                         :color? color?
                                         :at (:at parsed)
                                         :output collected})]
    (when collected
      (pager/page @collected color? pager shell))
    (u/errln (:summary result))
    (exit-unless-complete result (pos? (get-in result [:counts :failed])))))

(defn tree-command [args config]
  (let [parsed (:opts (parse-command-line
                       args
                       {:options (options/for-command "tree")
                        :usage "tree [options]"
                        :description "Print the repositories as a tree of the filesystem."}))
        directory (config/config-directory)]
    (when-not directory (exit-no-config-directory))
    (let [nodes (exit-on-error "Configuration error: "
                               (fn [] (tree/build directory config (:repositories parsed))))]
      (when (empty? nodes)
        (exit-unconfigured {:directory directory}))
      (let [color? (color-output?)]
        (print-tree (tree/render nodes color?)
                    color?
                    (when-not (:no-pager parsed) (:pager config))
                    (get-in config [:settings :shell]))))))

(defn custom-command-handler
  "A handler that uses `description` for help and runs `command`. The
  arguments after the first -- are passed on to the command."
  [command description show-output jobs repository-settings pager paged?]
  (let [show-output (or show-output run/default-show-output)]
    (fn [args]
      (let [separator (index-of args "--")
            parsed (:opts (parse-command (if separator (subvec args 0 separator) args)
                                         "run"
                                         {:usage (str (get args 0) " [options] [-- ARG...]")
                                          :description description
                                          :defaults {"show-output" show-output
                                                     "jobs" (str (or jobs parallel/default-jobs))}}
                                         repository-settings))
            arguments (if separator (subvec args (inc separator)) [])]
        (run-selected (run/with-arguments command arguments (get repository-settings :shell))
                      parsed
                      repository-settings
                      pager
                      paged?)))))

(defn run-command [args jobs repository-settings pager]
  (let [{parsed :opts command :args}
        (parse-command args
                       "run"
                       {:usage "run [options] CMD [CMD-ARGS]..."
                        :description "Run a command in each configured repository beneath a path."
                        :defaults {"show-output" run/default-show-output
                                   "jobs" (str (or jobs parallel/default-jobs))}
                        :positional? true}
                       repository-settings)]
    (when (empty? command)
      (u/errln "herd run needs a command")
      (leave 1))
    (run-selected command parsed repository-settings pager false)))

(defn completions-command [args subcommands filters]
  (let [remaining (:args (parse-command-line
                          args
                          {:options (options/for-command "completions")
                           :usage "completions SHELL"
                           :description
                           (str "Print a shell completion script for herd. SHELL is one of: "
                                (string/join ", " (completions/shells))
                                ".")
                           :positional? true}))
        script (when (= 1 (count remaining)) (completions/script (first remaining)))]
    (cond
      (= remaining ["commands"])
        (println (completions/subcommand-lines (subcommands)))
      (= remaining ["filters"])
        (println (completions/filter-lines (filters)))
      script
        (print script)
      :else
        (do (u/errln "herd completions needs one of: " (string/join ", " (completions/shells)))
            (leave 1)))))

(defn self-update-command [args]
  (let [remaining (:args (parse-command-line
                          args
                          {:options (options/for-command "self-update")
                           :usage "self-update [VERSION]"
                           :description
                           (str "Replace this herd with the latest release, or the release "
                                "VERSION names, such as v0.3.1 or 0.3.1.")
                           :positional? true}))]
    (when (> (count remaining) 1)
      (u/errln "usage error: herd self-update takes at most one version")
      (leave 1))
    (exit-on-error "self-update failed: "
                   (fn []
                     (let [executable (self-update/own-executable)]
                       ; Run from source, the executable is clozy, which is
                       ; not for herd to replace.
                       (when (u/starts? (fs/file-name executable) "clozy")
                         (u/fail "herd is running from source under " executable))
                       (self-update/update-executable version executable (first remaining)))))))

(defn custom-commands
  "The handler of each custom command that `config` holds."
  [config]
  (let [{repository-settings :settings jobs :jobs pager :pager definitions :commands} config]
    (into {}
          (map (fn [[command-name
                     {command :command
                      description :description
                      show-output :show-output
                      paged? :pager}]]
                 [command-name
                  {:run (custom-command-handler command
                                                description
                                                show-output
                                                jobs
                                                repository-settings
                                                pager
                                                paged?)
                   :help description}]))
          definitions)))

(defn built-in-subcommands
  "The subcommands by name, with their argument handler and one-line
  summary."
  [config]
  (let [{repository-settings :settings jobs :jobs pager :pager} config]
    {"clone" {:run (fn [args] (clone-command args repository-settings jobs))
              :help "Check out the configured repositories beneath a path."}
     "completions" {:run (fn [args]
                           (completions-command
                            args
                            (fn [] (merge (built-in-subcommands config) (custom-commands config)))
                            (fn []
                              (named-filters/descriptions (get repository-settings :filters {})))))
                    :help "Print a shell completion script for herd."}
     "list" {:run (fn [args] (list-command args repository-settings pager jobs))
             :help "Print the configured repositories beneath a path."}
     "tree" {:run (fn [args] (tree-command args config))
             :help "Print the repositories as a tree of the filesystem."}
     "run" {:run (fn [args] (run-command args jobs repository-settings pager))
            :help "Run a command in each configured repository beneath a path."}
     "self-update" {:run self-update-command
                    :help "Replace this herd with the latest release."}}))

(def built-in-subcommand-names
  "Names of the built-in subcommands, which a custom command may not reuse."
  (keys (built-in-subcommands {})))

(defn available-subcommands []
  (let [config (config/load-settings (config/settings-file-path) built-in-subcommand-names)]
    (merge (built-in-subcommands config) (custom-commands config))))

(defn- subcommand-list [subcommands]
  (string/join "\n"
               (map (fn [n] (format "  %-12s%s" n (get-in subcommands [n :help])))
                    (sort (keys subcommands)))))

(defn main [args]
  ; Answered before the configuration is read, so a broken one cannot stop it.
  (when (arguments/version-requested? args)
    (let [managed-by-uv (try (self-update/uv-tool-install? (self-update/own-executable))
                             (catch e false))]
      (println (str "herd " version (if managed-by-uv " (managed by uv)" "")))
      (leave 0)))
  (when (= "--licenses" (get args 1))
    (print licenses)
    (leave 0))
  ; Likewise, so that a broken configuration cannot stop herd from updating
  ; itself.
  (when (= "self-update" (get args 1))
    (self-update-command (subvec args 1))
    (leave 0))
  ; The options before the command do not depend on the configuration, and
  ; -c says which one to read.
  (let [spec (arguments/spec options/top-level {})
        {parsed :opts remaining :args}
        (exit-on-error "usage error: " (fn [] (arguments/parse (rest args) spec true)))]
    ; Only the first argument asks for these, and it was answered above.
    ; Help wins over them.
    (doseq [flag-name [:version :licenses]]
      (when (and (get parsed flag-name) (not (:help parsed)))
        (u/errln "usage error: --" (name flag-name) " applies only as the first argument")
        (leave 1)))
    (when-let [named (:config parsed)]
      (exit-on-error "Configuration error: " (fn [] (config/use-config named))))
    (exit-on-error "Configuration error: " config/pin-config)
    (let [subcommands (exit-on-error "Configuration error: " available-subcommands)
          help (fn []
                 (print (str "Usage: herd [options] COMMAND [ARGS]...\n\n"
                             "Manage multiple git/jj repositories.\n\n"
                             "Commands:\n"
                             (subcommand-list subcommands)
                             "\n\n"
                             "Options:\n" (cli/format-opts {:spec spec})
                             "\n\n"
                             "Run \"herd COMMAND --help\" for the options of a command.\n")))]
      (cond
        (:help parsed)
          (do (help) (leave 0))
        (empty? remaining)
          (do (help) (leave 1)))
      ; The handler reads the command name as its own program name.
      (if-let [subcommand (get subcommands (first remaining))]
        ((:run subcommand) remaining)
        (do (u/errln "Unknown command \"" (first remaining) "\"")
            (leave 1))))))

(main (vec (cons "herd" (command-line-args))))
(leave 0)
