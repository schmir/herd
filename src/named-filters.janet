# The named filters, and narrowing a repository list with them.

(defn- filter-where
  "Name a filter in an error message."
  [name]
  (string "filter " (describe name)))

(def- function-prefix
  ``Name prefix of the function that define-filter defines. The file runs in an
  environment of its own, so the prefix keeps a filter from replacing a core
  function of the same name.``
  "filter/")

(def- vcs-command-keys
  "Keys that hold the shell command of a filter for one VCS."
  [:sh-git :sh-jj])

(def- filter-keys
  "Keys a `:filters` entry may hold."
  [:sh ;vcs-command-keys :janet :use :doc])

(defn- validate-filter-entry
  ``Validate one `:filters` entry. It is a dictionary that says what it is:
  `{:sh command}`, `{:janet form}`, or a shell command for each VCS,
  `{:sh-git command :sh-jj command}` with either key or both, or
  `{:use steps}`, exactly one of them. A command is a non-empty string. The form is Janet code that the settings file holds as
  data, such as `(fn [entry] ...)`, and not text. It can also hold `:doc`, the
  text that completions show for the filter. The text is one line, because
  completions give each filter one line.``
  [name entry]
  (def where (filter-where name))
  (cond
    (dictionary? entry)
    (do
      (eachk key entry
        (unless (index-of key filter-keys)
          (error (string where " has an unknown key " (describe key)))))
      (def by-vcs? (truthy? (some (fn [key] (has-key? entry key)) vcs-command-keys)))
      (unless (= 1 (+ (if (has-key? entry :sh) 1 0)
                      (if by-vcs? 1 0)
                      (if (has-key? entry :janet) 1 0)
                      (if (has-key? entry :use) 1 0)))
        (error (string where " needs exactly one of :sh, :janet, :use, and :sh-git or :sh-jj")))
      (when (has-key? entry :use)
        (def steps (entry :use))
        (unless (and (indexed? steps) (not (empty? steps))
                     (all (fn [step] (and (string? step) (not (empty? step)))) steps))
          (error (string where " needs a non-empty array of filter names in :use"))))
      (each key [:sh ;vcs-command-keys]
        (when (has-key? entry key)
          (def value (entry key))
          (unless (and (string? value) (not (empty? value)))
            (error (string where " needs a non-empty string in " (describe key))))))
      (when (has-key? entry :janet)
        (def value (entry :janet))
        (unless (or (symbol? value) (and (tuple? value) (not (empty? value))))
          (error (string where " needs a Janet form in :janet, such as"
                         " (fn [entry] ...), and not a string"))))
      (when (has-key? entry :doc)
        (def doc-text (entry :doc))
        (unless (and (string? doc-text) (not (empty? doc-text))
                     (not (string/find "\n" doc-text)))
          (error (string where " needs a non-empty string of one line in :doc")))))

    (error (string where " needs a dictionary with :sh, :sh-git, :sh-jj, :janet or :use"))))

(defn- check-name
  "Raise unless `name` can name a filter."
  [name]
  (unless (and (string? name) (not (empty? name)))
    (error "filter names must be non-empty strings"))
  (when (string/has-prefix? "!" name)
    (error (string (filter-where name) " starts with \"!\", which"
                   " :use-filters reads as excluding a filter")))
  (when (string/find ":" name)
    (error (string (filter-where name) " contains \":\", which -f reads"
                   " as the start of the arguments of a filter"))))

(defn validate-registry
  ``Validate the `:filters` registry and return it. It maps a filter name to
  what it stands for, a shell command or a Janet function; every reference
  elsewhere names one of these, so a mistyped name is caught rather than
  silently selecting nothing.``
  [filters]
  (unless (dictionary? filters)
    (error ":filters must be a dictionary of names to filters"))
  (eachp [name entry] filters
    (check-name name)
    (validate-filter-entry name entry))
  filters)

(defn- text-of-kind
  "What the registry entry `entry` stands for if it is of `kind`, else nil."
  [entry kind]
  (get entry kind))

(defn- doc-line
  "The first line of the docstring `text`, or nil when there is none."
  [text]
  (when (string? text)
    (def line (string/trim (first (string/split "\n" text))))
    (unless (empty? line) line)))

(defn- expand-define-filter
  ``Define the list filter `name` in a Janet settings file: a function of `params`,
  with an optional docstring before them, that keeps an entry when it
  answers with a value other than nil or false.``
  [name & rest]
  ~(defn ,(symbol function-prefix name) ,;rest))

(defn- filter-environment
  ``A new environment for Janet filters. It has define-filter and the core
  library only. With `found`, a table, define-filter records its filter there
  as `{:function :doc}` when it compiles.``
  [&opt found]
  (def environment (make-env))
  (defn define [expand name & rest]
    (when found
      (unless (symbol? name) (error "define-filter needs a name"))
      (def filter-name (string name))
      (check-name filter-name)
      (when (has-key? found filter-name)
        (error (string (filter-where filter-name) " is defined twice")))
      (def doc-text (when (and (> (length rest) 2) (string? (first rest)))
                      (doc-line (first rest))))
      (put found filter-name
           (merge {:function (string function-prefix filter-name)}
                  (if doc-text {:doc doc-text} {}))))
    (expand name ;rest))
  (put environment 'define-filter
       @{:macro true :value (fn [name & rest] (define expand-define-filter name ;rest))})
  environment)

(defn load-code-file
  ``Run the Janet file `file` in a filter environment. Return
  `{:configure :filters}`: the function configure, which the file can
  define, or nil; and the list filters of the define-filter forms of the file,
  as registry entries `{:file :function :value :doc}`, with `:value` the
  function. The first line of a docstring is the `:doc` of the filter.``
  [file]
  (def found @{})
  (def environment (filter-environment found))
  (each form (parse-all (slurp file)) (eval form environment))
  (def configure (get (get environment 'configure) :value))
  (unless (or (nil? configure) (function? configure))
    (error "configure must be a function"))
  {:configure configure
   :filters (table/to-struct
              (tabseq [[name entry] :pairs found]
                name (merge entry
                            {:file file
                             :value (get (get environment (symbol (entry :function))) :value)})))})

(defn list-filter?
  "Whether `name` is a list filter in `registry`: one that narrows a list."
  [registry name]
  (def entry (get registry name))
  (not (nil? (or (text-of-kind entry :janet)
                 (text-of-kind entry :value)
                 (text-of-kind entry :use)))))

(defn checkout-filter-command
  ``The shell command the checkout filter `name` stands for, or nil. A filter
  with a command for each VCS gives a dictionary of them, by the keys
  :sh-git and :sh-jj.``
  [registry name]
  (def entry (get registry name))
  (or (text-of-kind entry :sh)
      (when (some (fn [key] (text-of-kind entry key)) vcs-command-keys)
        (struct ;(mapcat (fn [key]
                           (if-let [command (text-of-kind entry key)] [key command] []))
                         vcs-command-keys)))))

(defn filter-names
  "Every filter name in `registry`, sorted."
  [registry]
  (sorted (keys registry)))

(defn doc-of
  "The `:doc` of the filter `name` in `registry`, or nil when it has none."
  [registry name]
  (def entry (get registry name))
  (when (dictionary? entry) (entry :doc)))

(defn descriptions
  ``Each name in `registry` with its `:doc`, or with the expression or command
  it stands for when it has no `:doc`.``
  [registry]
  (table/to-struct
    (tabseq [[name entry] :pairs registry]
      name (or (doc-of registry name)
               (text-of-kind entry :sh)
               (text-of-kind entry :sh-jj)
               (text-of-kind entry :sh-git)
               (when-let [steps (text-of-kind entry :use)]
                 (string/join steps " "))
               (when-let [form (text-of-kind entry :janet)]
                 # One line, since completions give each filter one line.
                 (string/replace-all "\n" " " (string/format "%q" form)))
               (text-of-kind entry :file)))))

(defn help-section
  ``The section of a help text that lists the filters `names` of `registry`,
  or nil when there are none. A filter shows its `:doc`. A filter without a
  `:doc` shows its name only, because an expression or a command is too long
  for a help text.``
  [registry names]
  (unless (empty? names)
    (def width (max ;(map length names)))
    (string/join
      [" Filters:"
       ;(seq [name :in (sorted names)]
          (if-let [doc-text (doc-of registry name)]
            (string "  " name (string/repeat " " (- (+ 2 width) (length name))) doc-text)
            (string "  " name)))]
      "\n")))

(defn split-call
  ``Split `name`, as given with -f or -x, into a filter name and its
  arguments. After a single colon the arguments are separated by spaces, so
  NAME:A B gives A and B. After a longer run of colons that run separates
  them, so NAME:::A:::B gives A and B, and an argument can hold a space or a
  single colon. An empty argument is dropped. Return [filter-name arguments],
  or nil when `name` has no colon.``
  [name]
  (when-let [colon (string/find ":" name)]
    (var after colon)
    (while (= (get name after) (chr ":")) (++ after))
    (def run (string/slice name colon after))
    (def separator (if (= run ":") " " run))
    [(string/slice name 0 colon)
     (filter (fn [word] (not (empty? word)))
             (string/split separator (string/slice name after)))]))

(defn step
  ``Make a filter step, `{:name :exclude?}`. `name` is the filter name or the
  command as written. With `exclude?`, the step leaves out what it matches.``
  [name &opt exclude?]
  {:name name :exclude? (truthy? exclude?)})

(defn row-step
  ``The filter step that `name`, from a row's `:use-filters`, stands for. A
  leading "!" makes it an exclusion. Written NAME:ARG, it gets the filter
  `NAME` in `:filter` and the ARGs in `:arguments`, as -f does.``
  [name]
  (def exclude? (string/has-prefix? "!" name))
  (def written (if exclude? (string/slice name 1) name))
  (def made (step written exclude?))
  (if-let [[base arguments] (split-call written)]
    (struct ;(kvs made) :filter base :arguments arguments)
    made))

(defn step-label
  "The filter step `step` as `:use-filters` writes it, with \"!\" for an exclusion."
  [step]
  (string (if (step :exclude?) "!" "") (step :name)))

(defn require-list-filters
  ``Raise unless every one of `names`, a row's `:use-filters`, names a list
  filter in `registry`, with or without a leading "!" and with or without
  arguments after a colon. A checkout filter cannot narrow a list, since it
  runs in a checkout, so only the command line can use one. `where` says whose
  names they are. Return `names`.``
  [registry names where]
  (each written names
    (def made (row-step written))
    (def name (or (made :filter) (made :name)))
    (cond
      (list-filter? registry name) nil
      (checkout-filter-command registry name)
      (error (string where " names the command filter " (describe name)
                     ", which only the command line can use"))
      (error (string where " names an unknown filter " (describe name)))))
  names)

(defn- used-filters
  "The names of the filters that the `:use` steps of the filter `name` name."
  [registry name]
  (map (fn [written]
         (def made (row-step written))
         (or (made :filter) (made :name)))
       (or (text-of-kind (get registry name) :use) [])))

(defn- check-no-cycle
  "Raise when the filter `name` uses itself, directly or through others."
  [registry name trail]
  (when (index-of name trail)
    (error (string "filters use each other in a cycle: "
                   (string/join (map describe [;trail name]) " -> "))))
  (each used (used-filters registry name)
    (check-no-cycle registry used [;trail name])))

(defn check-uses
  ``Raise unless each `:use` filter in `registry` names only list filters
  of `registry`, and none uses itself, directly or through others. A `:use`
  filter is a list filter. Return `registry`.``
  [registry]
  (eachp [name entry] registry
    (when-let [steps (text-of-kind entry :use)]
      (require-list-filters registry steps (filter-where name))))
  (each name (keys registry)
    (check-no-cycle registry name @[]))
  registry)

(defn- janet-predicate
  ``The function of the filter `filter-name` in `registry`, for the filter
  `name` as written. A filter that the settings file defines has it already,
  from when herd ran the file, so the file is not run again. The form of a
  `:janet` entry is compiled here, in a new environment, so the filter cannot
  reach the bindings of herd.``
  [registry filter-name name]
  (def entry (get registry filter-name))
  (def predicate
    (if-let [value (text-of-kind entry :value)]
      value
      (do
        (def environment (filter-environment))
        (try (eval (text-of-kind entry :janet) environment)
          ([err] (error (string (filter-where name) " failed to compile: " err)))))))
  (unless (function? predicate)
    (error (string (filter-where name) " did not evaluate to a function")))
  predicate)

(defn- check-arity
  ``Raise unless `predicate` takes an entry and the `arguments` of the call.
  A filter that takes arguments is a function of the entry and then of those
  arguments.``
  [predicate name arguments]
  (def {:min-arity low :max-arity high} (disasm predicate))
  (def count (+ 1 (length arguments)))
  (unless (<= low count high)
    (error (string (filter-where name) " is called with "
                   (length arguments) " argument"
                   (if (= 1 (length arguments)) "" "s")
                   ", but its function takes an entry and "
                   (if (= low high)
                     (string (- low 1) " more")
                     (string "at least " (- low 1)))))))

(defn apply-janet-filter
  ``Return the repository list `entries`, decoded JSON, without the entries
  that the function `predicate` rejects. The function is called with
  one entry, and then `arguments`, and keeps it when it answers with
  anything but nil or false. With `exclude?`, it keeps the entries that the
  function rejects. `name` is the filter as written, for error messages.``
  [entries name predicate &opt exclude? arguments]
  (default arguments [])
  (check-arity predicate name arguments)
  (unless (indexed? entries)
    (error (string (filter-where name) " needs an array of repositories")))
  (filter
    (fn [entry]
      (def kept
        (try (predicate entry ;arguments)
          ([err] (error (string (filter-where name) " failed: " err)))))
      (if exclude? (not kept) (truthy? kept)))
    entries))


(defn apply-filters
  ``Return the repository list `entries`, decoded JSON, narrowed by each
  filter step in `steps`, in order. A step with `:exclude?` keeps what its
  filter leaves out. A filter with `:use` stands for a run of steps: it keeps
  what they all keep, and takes no arguments. Naming no step hands back
  `entries` untouched.``
  [entries steps registry]
  (var narrowed entries)
  (each step steps
    (def name (or (step :filter) (step :name)))
    (def used (text-of-kind (get registry name) :use))
    (set narrowed
         (if used
           (do
             (unless (empty? (get step :arguments []))
               (error (string (filter-where (step :name)) " takes no arguments")))
             (def kept (apply-filters narrowed (map row-step used) registry))
             (if (step :exclude?)
               (let [keep-set (tabseq [entry :in kept] entry true)]
                 (filter (fn [entry] (not (get keep-set entry))) narrowed))
               kept))
           (apply-janet-filter narrowed (step :name)
                               (janet-predicate registry name (step :name))
                               (step :exclude?) (step :arguments)))))
  narrowed)

(defn narrow
  ``Return the repository list `entries`, decoded JSON, narrowed by the list
  filter steps of a row, `row-steps`, and then by the filter steps given with
  -f and -x, `command-line-steps`. `registry` holds the list filters.
  `default-vcs` is the name of the VCS that the row gives to an entry that
  sets none, or nil. A filter function reads it with `(dyn :herd-default-vcs)`.``
  [registry entries row-steps command-line-steps &opt default-vcs]
  (with-dyns [:herd-default-vcs default-vcs]
    (apply-filters (apply-filters entries row-steps registry)
                   command-line-steps registry)))
