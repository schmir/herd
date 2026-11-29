# The named filters, and narrowing a repository list with them.

(import spork/path)

(defn- filter-where
  "Name a filter in an error message."
  [name]
  (string "filter " (describe name)))

(def filters-file-name
  "The file beside the settings file whose filter functions herd finds."
  "filter.janet")

(def- function-prefix
  ``Name prefix of the function that define-filter defines. The file runs in an
  environment of its own, so the prefix keeps a filter from replacing a core
  function of the same name.``
  "filter/")

(def- filter-kinds
  "What a filter can be in the settings file: a shell command, or a Janet function."
  [:sh :janet])

(defn- validate-filter-entry
  ``Validate one `:filters` entry. It is a dictionary that says what it is:
  `{:sh command}` or `{:janet form}`, exactly one of them. The command is a
  non-empty string. The form is Janet code that the settings file holds as
  data, such as `(fn [entry] ...)`, and not text. It can also hold `:doc`, the
  text that completions show for the filter. The text is one line, because
  completions give each filter one line.``
  [name entry]
  (def where (filter-where name))
  (cond
    (dictionary? entry)
    (do
      (eachk key entry
        (unless (index-of key [;filter-kinds :doc])
          (error (string where " has an unknown key " (describe key)))))
      (def kinds (seq [kind :in filter-kinds :when (has-key? entry kind)] kind))
      (unless (= 1 (length kinds))
        (error (string where " needs exactly one of :sh and :janet")))
      (def kind (first kinds))
      (def value (entry kind))
      (case kind
        :sh (unless (and (string? value) (not (empty? value)))
              (error (string where " needs a non-empty string in :sh")))
        :janet (unless (or (symbol? value) (and (tuple? value) (not (empty? value))))
                 (error (string where " needs a Janet form in :janet, such as"
                                " (fn [entry] ...), and not a string"))))
      (when (has-key? entry :doc)
        (def doc-text (entry :doc))
        (unless (and (string? doc-text) (not (empty? doc-text))
                     (not (string/find "\n" doc-text)))
          (error (string where " needs a non-empty string of one line in :doc")))))

    (error (string where " needs a dictionary with :sh or :janet"))))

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

(defn- janet-filter-forms
  ``The Janet forms the list filter `name` stands for, or nil. The form of a
  filter in the settings file is already data. The forms of a discovered
  filter are read from the filters file when the filter is applied, so only a
  command that applies the filter needs the file.``
  [registry name]
  (def entry (get registry name))
  (if-let [form (text-of-kind entry :janet)]
    [form]
    (when-let [file (text-of-kind entry :file)]
      (def source
        (try (slurp file)
          ([err] (error (string (filter-where name) " cannot read " file ": " err)))))
      (try (parse-all source)
        ([err] (error (string (filter-where name) " is not valid Janet: " err)))))))

(defn- doc-line
  "The first line of the docstring `text`, or nil when there is none."
  [text]
  (when (string? text)
    (def line (string/trim (first (string/split "\n" text))))
    (unless (empty? line) line)))

(defn discover
  ``The filters that the filters file in `directory` defines, as registry
  entries, `{:file :function :doc}`, or an empty dictionary without the file. A filter is a top-level
  `define-filter` form. The file is read as text and not run, so finding
  filters costs nothing and runs no code; the file runs when a command
  applies one of its filters. The first line of the docstring is the `:doc`
  of the filter.``
  [directory]
  (def file (path/join directory filters-file-name))
  (def found @{})
  (when (os/stat file :mode)
    (def forms
      (try (parse-all (slurp file))
        ([err] (error (string file ": " err)))))
    (each form forms
      (when (and (tuple? form) (> (length form) 1)
                 (= 'define-filter (first form))
                 (symbol? (form 1)))
        (def filter-name (string (form 1)))
        (try (check-name filter-name)
          ([err] (error (string file ": " err))))
        (def doc-text (when (and (> (length form) 3) (string? (form 2)))
                        (doc-line (form 2))))
        (put found filter-name
             (merge {:file file :function (string function-prefix filter-name)}
                    (if doc-text {:doc doc-text} {}))))))
  (table/to-struct found))

(defn- expand-define-filter
  ``Define the filter `name` in a Janet filter file: a function of `params`,
  with an optional docstring before them, that keeps an entry when it
  answers with a value other than nil or false.``
  [name & rest]
  ~(defn ,(symbol function-prefix name) ,;rest))

(defn- filter-environment
  "A new environment for Janet filters. It has define-filter and the core library only."
  []
  (def environment (make-env))
  (put environment 'define-filter @{:macro true :value expand-define-filter})
  environment)

(defn list-filter?
  "Whether `name` is a list filter in `registry`: one that narrows a list."
  [registry name]
  (def entry (get registry name))
  (not (nil? (or (text-of-kind entry :janet)
                 (text-of-kind entry :file)))))

(defn checkout-filter-command
  "The shell command the checkout filter `name` stands for, or nil."
  [registry name]
  (text-of-kind (get registry name) :sh))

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

(defn step
  ``Make a filter step, `{:name :exclude?}`. `name` is the filter name or the
  command as written. With `exclude?`, the step leaves out what it matches.``
  [name &opt exclude?]
  {:name name :exclude? (truthy? exclude?)})

(defn row-step
  ``The filter step that `name`, from a row's `:use-filters`, stands for. A
  leading "!" makes it an exclusion.``
  [name]
  (if (string/has-prefix? "!" name)
    (step (string/slice name 1) true)
    (step name)))

(defn step-label
  "The filter step `step` as `:use-filters` writes it, with \"!\" for an exclusion."
  [step]
  (string (if (step :exclude?) "!" "") (step :name)))

(defn require-list-filters
  ``Raise unless every one of `names`, a row's `:use-filters`, names a list
  filter in `registry`, with or without a leading "!". A checkout filter
  cannot narrow a list, since it runs in a checkout, so only the command line
  can use one. `where` says whose names they are. Return `names`.``
  [registry names where]
  (each written names
    (def name ((row-step written) :name))
    (cond
      (list-filter? registry name) nil
      (checkout-filter-command registry name)
      (error (string where " names the command filter " (describe name)
                     ", which only the command line can use"))
      (error (string where " names an unknown filter " (describe name)))))
  names)

(defn- janet-predicate
  ``Compile `forms`, Janet forms, for the filter `name`. The filter is the
  function that `function` names, or else the value of the last form. The
  other forms can define what that function uses. The environment is new, so
  a filter cannot reach the bindings of herd.``
  [name forms &opt function]
  (def environment (filter-environment))
  (var predicate nil)
  (try (each form forms (set predicate (eval form environment)))
    ([err] (error (string (filter-where name) " failed to compile: " err))))
  (when function
    (set predicate (get (get environment (symbol function)) :value)))
  (unless (function? predicate)
    (error (string (filter-where name) " did not evaluate to a function")))
  predicate)

(defn apply-janet-filter
  ``Return the repository list `entries`, decoded JSON, without the entries
  that the Janet function in `forms` rejects. The function is called with
  one entry and keeps it when it answers with anything but nil or false.
  With `exclude?`, it keeps the entries that the function rejects. `function`
  names the function in `forms` that is the filter; without it the filter
  is the value of the last form.``
  [entries name forms &opt exclude? function]
  (def predicate (janet-predicate name forms function))
  (unless (indexed? entries)
    (error (string (filter-where name) " needs an array of repositories")))
  (filter
    (fn [entry]
      (def kept
        (try (predicate entry)
          ([err] (error (string (filter-where name) " failed: " err)))))
      (if exclude? (not kept) (truthy? kept)))
    entries))


(defn apply-filters
  ``Return the repository list `entries`, decoded JSON, narrowed by each
  filter step in `steps`, in order. A step with `:exclude?` keeps what its
  filter leaves out. Naming none hands back `entries` untouched.``
  [entries steps registry]
  (var narrowed entries)
  (each step steps
    (def name (step :name))
    (def forms (janet-filter-forms registry name))
    (set narrowed
         (apply-janet-filter narrowed name forms (step :exclude?)
                             (text-of-kind (get registry name) :function))))
  narrowed)

(defn narrow
  ``Return the repository list `entries`, decoded JSON, narrowed by the list
  filter steps of a row, `row-steps`, and then by the filter steps given with
  -f and -x, `command-line-steps`. `registry` holds the list filters.``
  [registry entries row-steps command-line-steps]
  (apply-filters (apply-filters entries row-steps registry)
                 command-line-steps registry))
