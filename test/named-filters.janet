# Tests for narrowing repository lists with named filters.
(use spork/test)
(import spork/path)
(import spork/sh)
(import ../src/config)
(import ../src/named-filters)

(start-suite "named-filters")

(defn- exclude
  "A filter step that leaves out what `name` matches."
  [name]
  (named-filters/step name true))

(defn- steps
  "The filter steps for `items`: a name, or a step that `exclude` made."
  [& items]
  (map (fn [item] (if (string? item) (named-filters/step item) item)) items))

(var fixture-count 0)

(defn- fixture
  "A fresh empty directory for one test, named so parallel runs cannot collide."
  []
  (++ fixture-count)
  (def dir (path/join (os/getenv "TMPDIR" "/tmp")
                      (string "herd-filter-test-" (os/getpid) "-" fixture-count)))
  (sh/rm dir)
  (sh/create-dirs dir)
  (os/realpath dir))

(defmacro- with-fixture
  ``Run `body` with `dir` bound to a fresh empty directory, removed however
  the body ends. A failing assertion carries on to the removal by itself; an
  error does not, and would otherwise leave the directory behind.``
  [dir & body]
  ~(let [,dir (fixture)]
     (defer (sh/rm ,dir)
       ,;body)))

(defn- error-message
  "Return the error a thunk raises as a string, or nil when it raises none."
  [thunk]
  (try (do (thunk) nil) ([err] (string err))))

# Filters take decoded JSON, as read-list-entries has it.
(def entries
  @[@{"path" "a" "ssh_url" "git@example.com:a.git"}
    @{"path" "b" "ssh_url" "git@example.com:b.git"}])

(defn- paths
  "The paths in a filter's answer, so assertions read as plain lists."
  [answer]
  (map (fn [repository] (repository "path")) answer))

(defn- keeps-paths
  "A Janet filter that keeps the entries whose path is one of `wanted`."
  [& wanted]
  {:janet ~(fn [entry] (truthy? (index-of (entry "path") (quote ,wanted))))})

(defn- logging
  "A Janet filter that appends `text` and a newline to `file` for each entry and keeps all."
  [file text]
  {:janet ~(fn [entry] (spit ,file ,(string text "\n") :a) true)})

(defn- log-lines
  "The lines of the log `file`, or none when nothing was logged."
  [file]
  (if (os/stat file) (string/split "\n" (string/trimr (slurp file))) @[]))

# --- validate-registry ----------------------------------------------------

(assert-error "the filter registry must be a dictionary"
              (named-filters/validate-registry []))
(assert-error "a filter needs a dictionary"
              (named-filters/validate-registry {"active" 1}))
(assert-error "a string is not a filter"
              (named-filters/validate-registry {"active" "[?schedules]"}))
(assert-no-error "a filter can be a shell command or Janet source"
                 (named-filters/validate-registry
                   {"a" {:janet '(fn [e] true)} "b" {:sh "true"}}))
(assert-error "a filter dictionary needs a kind"
              (named-filters/validate-registry {"a" {}}))
(assert-error "a filter dictionary cannot be both"
              (named-filters/validate-registry {"a" {:janet '(fn [e] true) :sh "true"}}))
(assert-error "a filter dictionary rejects other keys"
              (named-filters/validate-registry {"a" {:sh "true" :other 1}}))
(assert-error "a shell filter must not be empty"
              (named-filters/validate-registry {"a" {:sh ""}}))
(assert-error "a Janet filter must be a form"
              (named-filters/validate-registry {"a" {:janet 1}}))
(assert-error "a Janet filter is not a string"
              (named-filters/validate-registry {"a" {:janet "(fn [e] true)"}}))
(assert-error "a Janet filter is not an empty form"
              (named-filters/validate-registry {"a" {:janet '()}}))
(assert-no-error "a Janet filter can be the name of a function"
                 (named-filters/validate-registry {"a" {:janet 'truthy?}}))
(assert-error "a filter name must not contain a colon"
              (named-filters/validate-registry {"a:b" {:sh "true"}}))
(assert-no-error "a filter of any kind can have a :doc"
                 (named-filters/validate-registry {"a" {:janet '(fn [e] true) :doc "Has a."}
                                                   "b" {:sh "true" :doc "Always."}}))
(assert-error "a :doc alone is not a filter"
              (named-filters/validate-registry {"a" {:doc "Has a."}}))
(assert-error "a :doc must be a string"
              (named-filters/validate-registry {"a" {:sh "true" :doc 1}}))
(assert-error "a :doc must not be empty"
              (named-filters/validate-registry {"a" {:sh "true" :doc ""}}))
(assert-error "a :doc must be one line"
              (named-filters/validate-registry {"a" {:sh "true" :doc "one\ntwo"}}))

# --- the kinds a registry tells apart ---------------------------------------

(def kinds-registry
  (named-filters/validate-registry
    {"a" {:janet '(fn [e] true)} "b" {:sh "false"} "c" {:sh "true"}}))

(assert (named-filters/list-filter? kinds-registry "a")
        "a :janet entry is a list filter")
(assert (not (named-filters/list-filter? kinds-registry "b"))
        "a :sh entry is not a list filter")
(assert (not (named-filters/list-filter? kinds-registry "absent"))
        "a name the registry lacks is not one either")
(assert (= "true" (named-filters/checkout-filter-command kinds-registry "c"))
        "a :sh entry stands for its command")
(assert (nil? (named-filters/checkout-filter-command kinds-registry "a"))
        "a list filter stands for no command")
(assert (nil? (named-filters/checkout-filter-command kinds-registry "absent"))
        "nor does a name the registry lacks")
(assert (deep= @["a" "b" "c"] (named-filters/filter-names kinds-registry))
        "the names come sorted, whatever the kind")
(assert (deep= {"a" "(fn [e] true)" "b" "false" "c" "true"}
               (named-filters/descriptions kinds-registry))
        "each name is described by its source or command")
(assert (deep= {"a" "Has a." "b" "Always." "c" "true"}
               (named-filters/descriptions
                 {"a" {:janet '(fn [e] true) :doc "Has a."} "b" {:sh "true" :doc "Always."} "c" {:sh "true"}}))
        "a :doc describes the filter in place of the source or command")
(assert (= "x" (named-filters/checkout-filter-command
                 {"a" {:sh "x" :doc "Has a."}} "a"))
        "a :doc does not change what the filter stands for")
(assert (empty? (named-filters/filter-names {})) "an empty registry has no names")

(def documented-registry
  (named-filters/validate-registry
    {"long-name" {:janet '(fn [e] true) :doc "Has a."} "b" {:sh "true" :doc "Always."}
     "c" {:janet '(fn [e] true)}}))
(assert (= "Has a." (named-filters/doc-of documented-registry "long-name"))
        "a filter has the :doc it was given")
(assert (nil? (named-filters/doc-of documented-registry "c"))
        "a filter without a :doc has none")
(assert (nil? (named-filters/doc-of documented-registry "absent"))
        "nor does a name the registry lacks")
(assert (= " Filters:\n  b          Always.\n  c\n  long-name  Has a."
           (named-filters/help-section documented-registry ["long-name" "c" "b"]))
        "the help lists the names sorted, each with its :doc if it has one")
(assert (= " Filters:\n  c"
           (named-filters/help-section documented-registry ["c"]))
        "the help lists only the names it is given")
(assert (nil? (named-filters/help-section documented-registry []))
        "no names, no section")

# --- check-names ----------------------------------------------------------

(assert-no-error "list filters may be named by a row"
                 (named-filters/require-list-filters kinds-registry ["a"] ":checkout-defaults"))
(assert-no-error "a row may name none"
                 (named-filters/require-list-filters kinds-registry [] ":checkout-defaults"))
(let [message (error-message
                (fn [] (named-filters/require-list-filters kinds-registry ["c"] ":checkout-defaults")))]
  (assert (and message (string/find `names the command filter "c"` message)
               (string/find "only the command line" message))
          "a row cannot name a checkout filter, which runs in a checkout")
  (assert (string/has-prefix? ":checkout-defaults " message) "and the row is named first"))
(let [message (error-message
                (fn [] (named-filters/require-list-filters kinds-registry ["a" "typo"]
                                                           ":checkouts row for \"w.json\"")))]
  (assert (and message (string/find `names an unknown filter "typo"` message))
          "an unknown name is named, not the whole row"))

# --- Janet filters --------------------------------------------------------

(def janet-registry
  (named-filters/validate-registry
    {"a-only" (keeps-paths "a")
     "two" {:janet '(do (fn [e] true) 1)}
     "value" {:janet '(+ 40 2)}
     "boom" {:janet '(fn [entry] (error "boom"))}
     "later" {:janet '(do (def wanted "a") (fn [entry] (= wanted (entry "path"))))}}))

(assert (named-filters/list-filter? janet-registry "a-only")
        "a :janet entry is a list filter")
(assert (= entries (named-filters/narrow janet-registry entries (steps) (steps)))
        "naming no filter hands the list back untouched")
(assert (deep= @["a"] (paths (named-filters/narrow janet-registry entries (steps "a-only") (steps))))
        "a Janet filter keeps the entries its function accepts")
(assert (deep= @["b"] (paths (named-filters/narrow janet-registry entries (steps) (steps (exclude "a-only")))))
        "an exclusion keeps the others")
(assert (deep= @["a"] (paths (named-filters/narrow janet-registry entries (steps "later") (steps))))
        "earlier forms can define what the function uses")
(assert (empty? (named-filters/narrow janet-registry entries (steps "a-only") (steps (exclude "a-only"))))
        "a filter and its exclusion leave nothing")

(each [name text] [["two" "did not evaluate to a function"]
                   ["value" "did not evaluate to a function"]
                   ["boom" "boom"]]
  (def message
    (error-message (fn [] (named-filters/narrow janet-registry entries (steps name) (steps)))))
  (assert (and message (string/find (string "filter " (describe name)) message)
               (string/find text message))
          (string "a broken Janet filter reports: " text)))

(assert (string/find "needs an array of repositories"
                     (error-message
                       (fn [] (named-filters/narrow janet-registry @{"a" 1} (steps "a-only") (steps)))))
        "a list that is not an array is refused")

# A row's filters narrow first, then those named with -f and -x, and each
# filter is handed what the one before it kept.
(with-fixture dir
  (def log (path/join dir "log"))
  (def registry
    (named-filters/validate-registry
      {"row" (logging log "row")
       "cli" (logging log "cli")
       "a-only" (keeps-paths "a")}))
  (named-filters/narrow registry @[@{"path" "a"}] (steps "row") (steps "cli"))
  (assert (deep= @["row" "cli"] (log-lines log))
          "a row's filters narrow first, then those named with -f")
  (os/rm log)
  (named-filters/apply-filters entries (steps "a-only" "cli") registry)
  (assert (= 1 (length (log-lines log)))
          "each filter is handed only what the one before it kept"))

# Order matters: an excluded filter narrows what the one before it kept.
(let [listing @[@{"path" "one" "tier" 1} @{"path" "two" "tier" 2}]
      registry (named-filters/validate-registry
                 {"one" (keeps-paths "one")
                  "tier-2" {:janet '(fn [entry] (= 2 (entry "tier")))}})
      selected (fn [& items] (paths (named-filters/apply-filters listing (steps ;items) registry)))]
  (assert (deep= (selected "one" "tier-2") (selected "tier-2" "one"))
          "predicates commute, so naming them either way round agrees")
  (assert (deep= @["two"] (selected (exclude "one")))
          "an excluded filter keeps what the filter leaves out")
  (assert (empty? (selected "one" (exclude "one")))
          "an excluded filter narrows what the one before it kept")
  (assert (deep= @["two"] (selected (exclude "one") (exclude "one")))
          "excluding twice leaves out nothing the first exclusion kept"))

# --- the filters file -----------------------------------------------------

(defn discover
  "The filters of the settings file `file`."
  [file]
  ((named-filters/load-code-file file) :filters))

(with-fixture dir
  (def file (path/join dir "config.janet"))
  (spit file "")
  (assert (deep= {} (discover file)) "a file without define forms has no filters")
  (assert (nil? ((named-filters/load-code-file file) :configure))
          "and no function configure")
  (spit file "(defn configure [settings] (merge settings {:jobs (+ 1 1)}))\n")
  (assert (= [1 2] (let [result (((named-filters/load-code-file file) :configure) {:a 1})]
                     [(result :a) (result :jobs)]))
          "the function configure takes the settings and gives the new ones")
  (spit file "(def configure 1)\n")
  (assert (string/find "must be a function"
                       (error-message (fn [] (named-filters/load-code-file file))))
          "configure is a function")
  (spit file
        (string "(defn configure [s] s)\n(define-filter all [entry] true)\n"))
  (def registry (discover file))
  (assert (named-filters/list-filter? registry "all")
          "a file with config still defines filters")
  (assert (= 2 (length (named-filters/narrow registry entries (steps "all") (steps))))
          "and runs them"))

(with-fixture dir
  (spit (path/join dir "config.janet")
        (string "(define-filter only-a\n  \"Keep a.\\nMore.\"\n  [entry]\n  (= \"a\" (entry \"path\")))\n"
                "(define-filter all [entry] true)\n"
                "(defn filter-other [entry] true)\n"
                "(defn helper [entry] true)\n"))
  (def found (discover (path/join dir "config.janet")))
  (assert (deep= @["all" "only-a"] (sorted (keys found)))
          "only define-filter forms are filters")
  (assert (= "Keep a." ((found "only-a") :doc)) "the first docstring line is the doc")
  (assert (nil? ((found "all") :doc)) "a filter without a docstring has no doc")
  (def registry found)
  (assert (deep= @["a"]
                 (paths (named-filters/narrow registry entries (steps "only-a") (steps))))
          "a filter of the file filters the list")
  (assert (= 2 (length (named-filters/narrow registry entries (steps "all") (steps))))
          "so does one without a docstring"))

(with-fixture dir
  (def file (path/join dir "config.janet"))
  (spit file "(def wanted \"b\")\n(define-filter mine [entry] (= wanted (entry \"path\")))\n")
  (def registry (discover (path/join dir "config.janet")))
  (assert (deep= @["b"] (paths (named-filters/narrow registry entries (steps "mine") (steps))))
          "a filter of the file can use what the file defines")
  (os/rm file)
  (assert (deep= @["b"] (paths (named-filters/narrow registry entries (steps "mine") (steps))))
          "the file is not read again when the filter is applied")
  (spit file "(define-filter bad:name [entry] true)\n")
  (assert (string/find "contains \":\""
                       (error-message (fn [] (discover (path/join dir "config.janet")))))
          "a name that no filter can have is refused"))

(with-fixture dir
  (def file (path/join dir "config.janet"))
  (def log (path/join dir "runs"))
  (spit file
        (string "(spit " (describe log) " \"x\" :ab)\n"
                "(define-filter always [entry] true)\n"))
  (def registry (discover file))
  (named-filters/narrow registry entries (steps "always") (steps))
  (named-filters/narrow registry entries (steps "always") (steps))
  (assert (= "x" (string (slurp log))) "the code of the file runs once, however often a filter runs"))

# --- shell filters in the registry ----------------------------------------

(let [registry (named-filters/validate-registry
                 {"plain" {:sh "true" :doc "Plain."}
                  "by-vcs" {:sh-git "git true" :sh-jj "jj true"}
                  "jj-only" {:sh-jj "jj true"}})]
  (assert (= "true" (named-filters/checkout-filter-command registry "plain"))
          "a shell filter is a command filter")
  (assert (not (named-filters/list-filter? registry "plain")) "and not a list filter")
  (assert (deep= {:sh-git "git true" :sh-jj "jj true"}
                 (named-filters/checkout-filter-command registry "by-vcs"))
          "a shell filter can hold a command for each VCS")
  (assert (deep= {:sh-jj "jj true"} (named-filters/checkout-filter-command registry "jj-only"))
          "or for one of them")
  (assert (not (named-filters/list-filter? registry "by-vcs")) "it is not a list filter"))

(assert (string/find ":sh-git" (error-message (fn [] (named-filters/validate-registry {"a" {:sh-git ""}}))))
        "a command for a VCS is not empty")
(assert (string/find "exactly one"
                     (error-message (fn [] (named-filters/validate-registry {"a" {:sh "x" :sh-jj "y"}}))))
        ":sh does not go with a command for a VCS")
(assert (string/find "exactly one"
                     (error-message (fn [] (named-filters/validate-registry
                                             {"a" {:sh-jj "y" :janet '(fn [e] true)}}))))
        "nor does :janet")

# --- arguments of a filter -------------------------------------------------

(let [registry {"path" {:janet '(fn [entry wanted] (= wanted (entry "path")))}
                "any" {:janet '(fn [entry & wanted] (truthy? (index-of (entry "path") wanted)))}
                "plain" {:janet '(fn [entry] true)}}
      call (fn [name arguments &opt exclude?]
             (named-filters/apply-filters
               entries [{:name name :filter (first (string/split ":" name))
                         :arguments arguments :exclude? exclude?}]
               registry))]
  (assert (deep= @["b"] (paths (call "path:b" ["b"])))
          "the function gets the arguments after the entry")
  (assert (deep= @["a"] (paths (call "path:b" ["b"] true)))
          "an exclusion keeps what the function rejects")
  (assert (deep= @["a" "b"] (paths (call "any:a b" ["a" "b"])))
          "a function can take any number of arguments")
  (assert (string/find "called with 1 argument"
                       (error-message (fn [] (call "plain:x" ["x"]))))
          "a function that takes none refuses one")
  (assert (string/find "called with 0 arguments"
                       (error-message (fn [] (call "path" []))))
          "a function that needs one refuses none"))

(with-fixture dir
  (spit (path/join dir "config.janet")
        "(define-filter same [entry] true)\n(define-filter same [entry] false)\n")
  (assert (string/find "defined twice"
                       (error-message (fn [] (discover (path/join dir "config.janet")))))
          "a name belongs to one filter"))

(let [registry {"group" {:janet '(fn [entry name] (= name (entry "path")))}
                "here" {:sh "true"}}]
  (assert (deep= {:name "group:a" :exclude? false :filter "group" :arguments @["a"]}
                 (named-filters/row-step "group:a"))
          "a row filter written with arguments names its filter")
  (assert (deep= {:name "group:a b" :exclude? true :filter "group" :arguments @["a" "b"]}
                 (named-filters/row-step "!group:a b"))
          "after a \"!\", and with several arguments")
  (assert (deep= {:name "plain" :exclude? false} (named-filters/row-step "plain"))
          "a filter without arguments is as before")
  (named-filters/require-list-filters registry ["group:a" "!group:a"] "a row")
  (assert (string/find "unknown filter"
                       (error-message (fn [] (named-filters/require-list-filters registry ["nope:a"] "a row"))))
          "the name before the colon is checked")
  (assert (string/find "only the command line"
                       (error-message (fn [] (named-filters/require-list-filters registry ["here"] "a row"))))
          "a shell filter is for the command line only")
  (assert (deep= @["a"]
                 (paths (named-filters/narrow registry entries [(named-filters/row-step "group:a")] [])))
          "a row filter with arguments narrows a list"))

# --- read-repository-list ----------------------------------------------------------

# A generated list may carry more than herd needs, and more than herd would
# accept: the third entry here is not a repository at all.
(def listing
  (string `[{"path": "a", "ssh_url": "git@example.com:a.git"},`
          ` {"path": "b", "ssh_url": "git@example.com:b.git"},`
          ` {"note": "not a repository at all"}]`))

(def answers
  {"first" (keeps-paths "a")
   "second" (keeps-paths "b")
   "none" (keeps-paths)})

(defn- repository-paths
  "The paths that `config/read-repository-list` reads for `rows`."
  [config rows filters & more]
  (map (fn [repository] (repository :path))
       (config/read-repository-list config rows filters ;more)))

(with-fixture dir
  (def config (path/join dir "repos.json"))
  (def src (path/join dir "src"))
  (def vendor (path/join dir "vendor"))
  (spit config listing)
  (assert (deep= @[(path/join src "a")]
                 (repository-paths config @[{:anchor src :use-filters ["first"]}] answers))
          "a row's filter narrows what its file contributes")

  (spit config `[{"path": "org/a", "ssh_url": "u"}, {"path": "org/b", "ssh_url": "u"}]`)
  (assert (deep= @[(path/join src "a")]
                 (repository-paths config
                                   @[{:anchor src :use-filters ["org-a"] :strip-components 1}]
                                   {"org-a" (keeps-paths "org/a")}))
          "a row strips the paths of what its filter kept")

  # Reading the same file unfiltered fails on the third entry, so only
  # what a filter kept can have been validated above.
  (spit config listing)
  (assert (string/find "needs a string"
                       (error-message
                         (fn [] (config/read-repository-list config @[{:anchor src}] answers))))
          "an entry no filter removed still has to be a repository")

  (assert (deep= @[(path/join src "a") (path/join vendor "b")]
                 (repository-paths config
                                   @[{:anchor src :use-filters ["first"]}
                                     {:anchor vendor :use-filters ["second"]}]
                                   answers))
          "two rows take different parts of one file")

  (assert (empty? (repository-paths config @[{:anchor src :use-filters ["first"]}]
                                    answers (steps "none")))
          "a command-line filter narrows what the row already kept"))

# Rows sharing a filter chain share the work, which means the chain has to
# identify itself exactly. Joining names into one string cannot: a name is an
# arbitrary string, so any separator can appear inside one and two different
# chains can spell the same key. The second row would then be handed the
# first row's repositories and resolve them under its own anchor.
(with-fixture dir
  (def config (path/join dir "repos.json"))
  (def one (path/join dir "one"))
  (def two (path/join dir "two"))
  (def filters {"a\0b" (keeps-paths "x")
                "a" {:janet '(fn [entry] true)}
                "b" (keeps-paths "y")})
  (spit config `[{"path": "x", "ssh_url": "u"}, {"path": "y", "ssh_url": "u"}]`)
  (assert (deep= @[(path/join one "x") (path/join two "y")]
                 (repository-paths config
                                   @[{:anchor one :use-filters ["a\0b"]}
                                     {:anchor two :use-filters ["a" "b"]}]
                                   filters))
          "chains that merely spell alike are kept apart"))

# Keying on the chain still has to share the work it was there to share: two
# rows filtering alike differ only in where they land, so the filter runs once.
(with-fixture dir
  (def config (path/join dir "repos.json"))
  (def runs (path/join dir "runs"))
  (spit config `[{"path": "r", "ssh_url": "git@example.com:r.git"}]`)
  (def repositories
    (config/read-repository-list config
                                 @[{:anchor (path/join dir "one") :use-filters ["same"]}
                                   {:anchor (path/join dir "two") :use-filters ["same"]}
                                   {:anchor (path/join dir "three") :use-filters ["other"]}]
                                 {"same" (logging runs "run") "other" (logging runs "run")}))
  (assert (= 3 (length repositories)) "every row still contributes its checkout")
  (assert (= 2 (length (log-lines runs)))
          "the shared chain is filtered once, the distinct one again"))

# --- :use -------------------------------------------------------------------

(assert-error ":use needs steps"
              (named-filters/validate-registry {"a" {:use []}}))
(assert-error ":use needs strings"
              (named-filters/validate-registry {"a" {:use [1]}}))
(assert-error ":use cannot be combined with :sh"
              (named-filters/validate-registry {"a" {:use ["b"] :sh "true"}}))
(assert-no-error ":use with :doc is a filter"
                 (named-filters/validate-registry {"a" {:use ["b"] :doc "x"}}))

(def use-registry
  {"a-only" (keeps-paths "a")
   "b-only" (keeps-paths "b")
   "both" {:use ["a-only" "b-only"]}
   "not-a" {:use ["!a-only"]}
   "chain" {:use ["not-a"]}})

(assert (named-filters/list-filter? use-registry "both") ":use makes a list filter")
(assert (= use-registry (named-filters/check-uses use-registry)))
(assert (deep= @[] (paths (named-filters/narrow use-registry entries (steps) (steps "both"))))
        "steps run in order, so a path cannot be both")
(assert (deep= @["b"] (paths (named-filters/narrow use-registry entries (steps) (steps "not-a"))))
        "a step with ! keeps what the filter leaves out")
(assert (deep= @["a"] (paths (named-filters/narrow use-registry entries (steps) (steps (exclude "not-a")))))
        "-x of a :use filter keeps what the whole run leaves out")
(assert (deep= @["a"] (paths (named-filters/narrow use-registry entries (steps) (steps (exclude "chain")))))
        "a :use filter can use another")
(assert (deep= @["b"] (paths (named-filters/narrow use-registry entries (steps "chain") (steps)))))
(assert (string/find "takes no arguments"
                     (error-message
                       (fn [] (named-filters/narrow use-registry entries (steps)
                                                    [(named-filters/row-step "not-a:x")]))))
        "a :use filter takes no arguments")

(assert (string/find "unknown filter"
                     (error-message (fn [] (named-filters/check-uses {"a" {:use ["nope"]}}))))
        "a step must name a filter")
(assert (string/find "command filter"
                     (error-message (fn [] (named-filters/check-uses
                                             {"a" {:use ["c"]} "c" {:sh "true"}}))))
        "a step cannot name a checkout filter")
(assert (string/find "in a cycle"
                     (error-message (fn [] (named-filters/check-uses
                                             {"a" {:use ["b"]} "b" {:use ["a"]}}))))
        "filters cannot use each other")
(assert (string/find "in a cycle"
                     (error-message (fn [] (named-filters/check-uses {"a" {:use ["a"]}}))))
        "a filter cannot use itself")

(end-suite)
