; The named filters, and narrowing a repository list with them.
(ns herd.named-filters
  (:require [babashka.fs :as fs]
            [clojure.edn :as edn]
            [herd.util :as u]))

(defn- filter-where [name]
  (str "filter " (u/describe name)))

(def- function-prefix
  "Name prefix of the function that define-filter defines. It keeps a filter
  from replacing a core function of the same name."
  "herd-filter--")

(def- vcs-command-keys [:sh-git :sh-jj])

(def- filter-keys #{:sh :sh-git :sh-jj :clj :use :doc})

(defn- form? [value]
  (or (symbol? value) (and (seq? value) (not (empty? value)))))

(defn- validate-filter-entry
  "Validate one :filters entry. It is a map that says what it is: {:sh
  command}, {:clj form}, a shell command for each VCS, {:sh-git command
  :sh-jj command} with either key or both, or {:use steps}, exactly one of
  them. A command is a non-empty string. The form is Clojure code that the
  settings file holds as data, such as (fn [entry] ...), and not text. It can
  also hold :doc, the one line that completions show for the filter."
  [name entry]
  (let [where (filter-where name)]
    (when-not (map? entry)
      (u/fail where " needs a map with :sh, :sh-git, :sh-jj, :clj or :use"))
    (doseq [key (keys entry)]
      (when-not (filter-keys key)
        (u/fail where " has an unknown key " (u/describe key))))
    (let [by-vcs? (boolean (some (fn [key] (contains? entry key)) vcs-command-keys))]
      (when-not (= 1
                   (+ (if (contains? entry :sh) 1 0)
                      (if by-vcs? 1 0)
                      (if (contains? entry :clj) 1 0)
                      (if (contains? entry :use) 1 0)))
        (u/fail where " needs exactly one of :sh, :clj, :use, and :sh-git or :sh-jj")))
    (when (contains? entry :use)
      (let [steps (:use entry)]
        (when-not (and (sequential? steps)
                       (not (empty? steps))
                       (every? (fn [step] (and (string? step) (not (empty? step)))) steps))
          (u/fail where " needs a non-empty vector of filter names in :use"))))
    (doseq [key (cons :sh vcs-command-keys)]
      (when (contains? entry key)
        (let [value (get entry key)]
          (when-not (and (string? value) (not (empty? value)))
            (u/fail where " needs a non-empty string in " (u/describe key))))))
    (when (contains? entry :clj)
      (when-not (form? (:clj entry))
        (u/fail where
                " needs a Clojure form in :clj, such as"
                " (fn [entry] ...), and not a string")))
    (when (contains? entry :doc)
      (let [doc-text (:doc entry)]
        (when-not (and (string? doc-text)
                       (not (empty? doc-text))
                       (not (u/includes? doc-text "\n")))
          (u/fail where " needs a non-empty string of one line in :doc"))))))

(defn check-name
  "Raise unless `name` can name a filter."
  [name]
  (when-not (and (string? name) (not (empty? name)))
    (u/fail "filter names must be non-empty strings"))
  (when (u/starts? name "!")
    (u/fail (filter-where name)
            " starts with \"!\", which"
            " :use-filters reads as excluding a filter"))
  (when (u/includes? name ":")
    (u/fail (filter-where name)
            " contains \":\", which -f reads"
            " as the start of the arguments of a filter")))

(defn validate-registry
  "Validate the :filters registry and return it. It maps a filter name to
  what it stands for, a shell command or a Clojure function."
  [filters]
  (when-not (map? filters)
    (u/fail ":filters must be a map of names to filters"))
  (doseq [[name entry] filters]
    (check-name name)
    (validate-filter-entry name entry))
  filters)

(defn- doc-line
  "The first line of the docstring `text`, or nil."
  [text]
  (when (string? text)
    (not-empty (string/trim (first (string/split text "\n" -1))))))

(def- define-filter-macro
  "The macro that config.clj uses to define a list filter."
  (list 'defmacro
        'define-filter
        ['name '& 'body]
        (list 'cons
              (list 'quote 'defn)
              (list 'cons (list 'symbol (list 'str function-prefix 'name)) 'body))))

(defn- found-filters
  "The list filters that the define-filter forms in `forms` define, by name,
  as {:function :doc}."
  [forms]
  (reduce (fn [found form]
            (if (and (seq? form) (= 'define-filter (first form)))
              (let [[_ name & more] form]
                (when-not (symbol? name) (u/fail "define-filter needs a name"))
                (let [filter-name (str name)
                      doc-text (when (and (> (count more) 2) (string? (first more)))
                                 (doc-line (first more)))]
                  (check-name filter-name)
                  (when (contains? found filter-name)
                    (u/fail (filter-where filter-name) " is defined twice"))
                  (assoc found
                         filter-name
                         (merge {:function (str function-prefix filter-name)}
                                (if doc-text {:doc doc-text} {})))))
              found))
          {}
          forms))

(defn load-code-file
  "Load the Clojure file `file`. Return {:configure :filters}: the function
  configure, which the file can define, or nil; and the list filters of the
  define-filter forms of the file, as registry entries {:file :function
  :value :doc}, with :value the function."
  [file]
  (let [forms (try (edn/read-all (slurp file))
                   (catch e (u/fail (u/message e))))
        found (found-filters forms)
        loaded (try (load-file file {:forms [define-filter-macro]})
                    (catch e (u/fail (u/message e))))
        configure (get loaded 'configure)]
    (when-not (or (nil? configure) (fn? configure))
      (u/fail "configure must be a function"))
    {:configure configure
     :filters (update-vals found
                           (fn [entry]
                             (assoc entry
                                    :file file
                                    :value (get loaded (symbol (:function entry))))))}))

(defn list-filter?
  "Whether `name` is a list filter in `registry`: one that narrows a list."
  [registry name]
  (let [entry (get registry name)]
    (some? (or (get entry :clj) (get entry :value) (get entry :use)))))

(defn checkout-filter-command
  "The shell command that the checkout filter `name` stands for, or nil. A
  filter with a command for each VCS gives a map of them, by the keys :sh-git
  and :sh-jj."
  [registry name]
  (let [entry (get registry name)]
    (or (get entry :sh)
        (not-empty (select-keys entry vcs-command-keys)))))

(defn filter-names
  "Every filter name in `registry`, sorted."
  [registry]
  (sort (keys registry)))

(defn doc-of [entry]
  (when (map? entry) (:doc entry)))

(defn descriptions
  "Each name in `registry` with its :doc, or with the expression or command
  it stands for when it has none."
  [registry]
  (update-vals registry
               (fn [entry]
                 (or (doc-of entry)
                     (:sh entry)
                     (:sh-jj entry)
                     (:sh-git entry)
                     (when-let [steps (:use entry)] (string/join " " steps))
                     (when-let [form (:clj entry)]
                       (string/replace (pr-str form) "\n" " "))
                     (:file entry)))))

(defn help-section
  "The section of a help text that lists the filters `names` of `registry`,
  or nil when there are none."
  [registry names]
  (when (seq names)
    (let [width (transduce (map count) max 0 names)]
      (string/join
       "\n"
       (cons "Filters:"
             (map (fn [name]
                    (if-let [doc-text (doc-of (get registry name))]
                      (str "  " name (u/repeat-str " " (- (+ 2 width) (count name))) doc-text)
                      (str "  " name)))
                  (sort names)))))))

(defn split-call
  "Split `name`, as given with -f or -x, into a filter name and its
  arguments. After a single colon the arguments are separated by spaces.
  After a longer run of colons that run separates them. An empty argument is
  dropped. Return [filter-name arguments], or nil when `name` has no colon."
  [name]
  (when-let [[_ base run arguments] (re-matches #"(?s)([^:]*)(:+)(.*)" name)]
    (let [separator (if (= run ":") " " run)]
      [base
       (filterv (fn [word] (not (empty? word)))
                (string/split arguments separator))])))

(defn step
  "Make a filter step, {:name :exclude?}. With `exclude?`, the step leaves
  out what it matches."
  ([name] (step name false))
  ([name exclude?] {:name name :exclude? (boolean exclude?)}))

(defn row-step
  "The filter step that `name`, from the :use-filters of a row, stands for. A
  leading ! makes it an exclusion. Written NAME:ARG, it gets the filter NAME
  in :filter and the ARGs in :arguments."
  [name]
  (let [exclude? (u/starts? name "!")
        written (if exclude? (subs name 1) name)
        made (step written exclude?)]
    (if-let [[base arguments] (split-call written)]
      (assoc made :filter base :arguments arguments)
      made)))

(defn step-label
  "The filter step as :use-filters writes it, with ! for an exclusion."
  [step]
  (str (if (:exclude? step) "!" "") (:name step)))

(defn require-list-filters
  "Raise unless every one of `names`, the :use-filters of a row, names a list
  filter in `registry`. `where` says whose names they are. Return `names`."
  [registry names where]
  (doseq [written names]
    (let [made (row-step written)
          name (or (:filter made) (:name made))]
      (cond
        (list-filter? registry name)
          nil
        (checkout-filter-command registry name)
          (u/fail where
                  " names the command filter "
                  (u/describe name)
                  ", which only the command line can use")
        :else
          (u/fail where " names an unknown filter " (u/describe name)))))
  names)

(defn- used-filters [registry name]
  (map (fn [written]
         (let [made (row-step written)]
           (or (:filter made) (:name made))))
       (or (get-in registry [name :use]) [])))

(defn- check-no-cycle [registry name trail]
  (when (some #{name} trail)
    (u/fail "filters use each other in a cycle: "
            (string/join " -> " (map u/describe (conj trail name)))))
  (doseq [used (used-filters registry name)]
    (check-no-cycle registry used (conj trail name))))

(defn check-uses
  "Raise unless each :use filter in `registry` names only list filters, and
  none uses itself. Return `registry`."
  [registry]
  (doseq [[name entry] registry]
    (when-let [steps (get entry :use)]
      (require-list-filters registry steps (filter-where name))))
  (doseq [name (sort (keys registry))]
    (check-no-cycle registry name []))
  registry)

(defn- compile-form
  "Compile the Clojure `form` of a :clj filter in a file of its own, so the
  filter cannot reach the bindings of herd. Return its value."
  [form]
  (let [file (fs/create-temp-file {:prefix (str "herd-filter-" (os/pid) "-") :suffix ".clj"})]
    (try
      (spit file (str "(def herd-filter " (pr-str form) ")\n"))
      (get (load-file file) 'herd-filter)
      (finally (try (fs/delete-if-exists file) (catch e nil))))))

(def- compiled-form
  "Compile the Clojure form of a :clj filter once per run."
  (memoize compile-form))

(defn- predicate-of
  "The function of the filter `filter-name` in `registry`, for the filter
  `name` as written. A filter that has :context? takes `context` first; the
  function returned takes the entry and the arguments, as any other does."
  [registry filter-name name context]
  (let [entry (get registry filter-name)
        predicate (if (contains? entry :value)
                    (:value entry)
                    (try (compiled-form (:clj entry))
                         (catch e (u/fail (filter-where name)
                                          " failed to compile: "
                                          (u/message e)))))]
    (when-not (fn? predicate)
      (u/fail (filter-where name) " did not evaluate to a function"))
    (if (:context? entry)
      (fn [entry & arguments] (apply predicate context entry arguments))
      predicate)))

(defn- keeps-entry?
  "Whether the function `predicate`, called with `entry` and then
  `arguments`, answers with a true value. `name` is the filter as written,
  for error messages."
  [predicate name entry arguments]
  (boolean (try (apply predicate entry arguments)
                (catch e
                  (if (= :ArityMismatch (:error e))
                    (u/fail (filter-where name)
                            " is called with "
                            (count arguments)
                            " argument"
                            (if (= 1 (count arguments)) "" "s")
                            ", but its function takes an entry and"
                            " another number of them")
                    (u/fail (filter-where name) " failed: " (u/message e)))))))

(defn- step-keeper
  "A function of an entry that says whether the filter step `step` keeps it.
  A filter with :use stands for a run of steps, keeps what they all keep,
  and takes no arguments. A step with :exclude? keeps what its filter leaves
  out."
  [registry step context]
  (let [name (or (:filter step) (:name step))
        arguments (get step :arguments [])
        used (get-in registry [name :use])
        keeps? (if used
                 (let [keepers (mapv (fn [used-step] (step-keeper registry used-step context))
                                     (map row-step used))]
                   (when (seq arguments)
                     (u/fail (filter-where (:name step)) " takes no arguments"))
                   (fn [entry] (every? (fn [keeper] (keeper entry)) keepers)))
                 (let [predicate (predicate-of registry name (:name step) context)]
                   (fn [entry] (keeps-entry? predicate (:name step) entry arguments))))]
    (if (:exclude? step)
      (fn [entry] (not (keeps? entry)))
      keeps?)))

(defn narrow
  "Return the repository list `entries` narrowed by the list filter steps of
  a row, and then by the filter steps given with -f and -x. An entry stays
  when every step keeps it, and a step is not asked once an earlier one
  rejected the entry. `default-vcs` is the name of the VCS that the row gives
  to an entry that sets none, or nil. The vcs filter reads it."
  [registry entries row-steps command-line-steps default-vcs]
  (let [steps (concat row-steps command-line-steps)
        context {:default-vcs default-vcs}
        keepers (mapv (fn [step] (step-keeper registry step context)) steps)]
    (when (and (seq keepers) (not (sequential? entries)))
      (u/fail (filter-where (:name (first steps))) " needs a vector of repositories"))
    (if (empty? keepers)
      entries
      (filterv (fn [entry] (every? (fn [keeper] (keeper entry)) keepers)) entries))))
