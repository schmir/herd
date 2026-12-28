; Choosing the repositories a command acts on, and saying why there are none.
(ns herd.selection
  (:require [babashka.fs :as fs]
            [herd.config :as config]
            [herd.location :as location]
            [herd.named-filters :as named-filters]
            [herd.sample :as sample]
            [herd.stages :as stages]
            [herd.util :as u]))

(defn- bare-word?
  "Whether `value` is a single word, which names a program, not a script."
  [value]
  (not (or (u/includes? value " ") (u/includes? value "\t") (u/includes? value "/"))))

(defn- mistyped? [value]
  (and (bare-word? value) (not (fs/which value))))

(defn- command-filter-call [registry name]
  (when-let [[base arguments] (named-filters/split-call name)]
    (when (named-filters/checkout-filter? registry base)
      [(get registry base) arguments])))

(defn- list-filter-call [registry name]
  (when-let [[base arguments] (named-filters/split-call name)]
    (when (named-filters/list-filter? registry base)
      [base arguments])))

(defn resolve-filters
  "Give each of the filter steps from -f and -x its :kind, in the order
  given: :list for a list filter, :checkout with a :checkout-filter for a
  checkout filter or a shell command, and :mistyped for a name that is
  neither a filter nor a command."
  [steps settings]
  (let [registry (get settings :filters {})]
    (mapv (fn [step]
            (let [name (:name step)
                  command (when (named-filters/checkout-filter? registry name)
                            (get registry name))
                  call (when (nil? command) (command-filter-call registry name))
                  list-call (list-filter-call registry name)]
              (cond
                (named-filters/list-filter? registry name)
                  (assoc step :kind :list)
                list-call
                  (assoc step :kind :list :filter (list-call 0) :arguments (list-call 1))
                call
                  (assoc step :kind :checkout :checkout-filter (call 0) :arguments (call 1))
                (and (nil? command) (mistyped? name))
                  (assoc step :kind :mistyped)
                :else
                  (assoc step
                         :kind
                           :checkout
                         :checkout-filter
                           (or command (stages/shell-filter name nil))))))
          steps)))

(defn- steps-of-kind [steps kind]
  (filterv (fn [step] (= kind (:kind step))) steps))

(defn list-steps [steps] (steps-of-kind steps :list))

(defn checkout-steps [steps] (steps-of-kind steps :checkout))

(defn- filters-in-play? [names settings]
  (or (seq names)
      (seq (get-in settings [:checkout-defaults :use-filters] []))
      (some (fn [row] (seq (get row :use-filters []))) (get settings :checkouts []))))

(defn- why-empty [options list-filters settings repositories anchors]
  (cond
    (and (empty? repositories) (filters-in-play? list-filters settings))
      {:kind :emptied-by-filters
       :list-filters list-filters
       :file-name (get settings :file-name config/settings-file-name)}
    (empty? repositories)
      {:kind :empty-catalog}
    (empty? anchors)
      {:kind :no-anchor-contains-path :at-path (:at-path options)}
    :else
      {:kind :none-beneath-path :at-path (:at-path options)}))

(defn- narrow-by-stages
  "Keep the `repositories` in the requested state that pass the checkout
  filter `steps`. An interrupt during a stage ends the selection there.
  Return {:repositories :interrupted?}."
  [options repositories steps shell]
  (try
    (let [by-state
          (if (:requested-state options)
            (stages/filter-by-state repositories (:requested-state options) (:jobs options))
            {:repositories repositories :interrupted? false})]
      (if (or (:interrupted? by-state) (empty? steps))
        by-state
        (stages/filter-by-commands (:repositories by-state)
                                   steps
                                   (:jobs options)
                                   shell
                                   (:at-path options))))
    (catch e
      (let [text (u/message e)]
        (throw (ex-info text {:stage-error text}))))))

(defn- select-in [directory options chosen settings]
  (let [list-filters (list-steps chosen)
        catalog (config/load-repository-catalog directory settings list-filters)]
    ; A placement whose list cannot be read only matters to a command that
    ; has to read it, and a catalog-only selection reads none.
    (when (and (:at-path options) (not (:catalog-only? options)))
      (when-let [needed (first (location/broken-at (:at-path options)
                                                   (:broken catalog)
                                                   (:all-anchors? options)))]
        (u/fail (:message needed))))
    (cond
      (and (empty? (:repository-lists catalog)) (empty? (:inline-lists catalog)))
        {:repositories []
         :catalog catalog
         :chosen chosen
         :reason {:kind :unconfigured :directory directory}}

      (:catalog-only? options)
        {:repositories [] :catalog catalog :chosen chosen}

      :else
        (let [repositories (:repositories catalog)
              anchors (if (:all-anchors? options)
                        (location/configured-anchors repositories)
                        (location/containing-anchors (:at-path options) repositories))
              located
              (location/locate-repositories-under-anchors (:at-path options) repositories anchors)
              ; Sampling costs a checksum, so it comes before the stages.
              sampled (if-let [bounds (:sample options)]
                        (sample/keep-sample located bounds)
                        located)
              commands (checkout-steps chosen)
              narrowed (narrow-by-stages options sampled commands (get settings :shell))
              selected (:repositories narrowed)]
          (if (:interrupted? narrowed)
            {:repositories [] :catalog catalog :chosen chosen :interrupted? true}
            {:repositories selected
             :catalog catalog
             :chosen chosen
             :reason (when (empty? selected)
                       (cond
                         (empty? located)
                           (why-empty options list-filters settings repositories anchors)
                         (empty? sampled)
                           {:kind :emptied-by-sample :of (count located) :sample (:sample options)}
                         :else
                           {:kind :emptied-by-state
                            :of (count sampled)
                            :requested-state (:requested-state options)
                            :command-flags (distinct (map (fn [step]
                                                            (if (:exclude? step) "-x" "-f"))
                                                          commands))}))})))))

(defn select
  "Select the repositories that `options` ask for from the catalog that
  `settings` describe. `options` holds :at-path, :all-anchors?,
  :filter-values, :sample, :requested-state, :jobs and :catalog-only?."
  [options settings]
  (let [chosen (resolve-filters (get options :filter-values []) settings)
        directory (or (:directory options) (config/config-directory))
        mistyped (first (steps-of-kind chosen :mistyped))]
    (cond
      mistyped
        {:repositories []
         :reason {:kind :mistyped-filter
                  :value (:name mistyped)
                  :known (named-filters/filter-names (get settings :filters {}))}}
      (nil? directory)
        {:repositories [] :reason {:kind :no-config-directory}}
      :else
        (select-in directory options chosen settings))))
