# Tests for narrowing repository lists with named filters.
(use spork/test)
(import spork/path)
(import spork/json)
(import spork/sh)
(import ../src/config)
(import ../src/named-filters)
(import ../src/process)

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

(defn- stub-filter
  ``Put a stand-in for the filter program on PATH and return its directory.
  The stub answers with `body` whatever it is handed, so these tests exercise
  herd's side of the exchange; JMESPath itself is the real program's business.
  It is called as `jp -- EXPRESSION` with the list on standard input, so the
  body reads the list from stdin and finds the expression at $2.``
  [dir body &opt status]
  (default status 0)
  (def bin (path/join dir "bin"))
  (sh/create-dirs bin)
  (def script (path/join bin named-filters/filter-executable))
  (spit script (string "#!/bin/sh\n" body "\nexit " status "\n"))
  (os/chmod script 8r755)
  bin)

(defmacro- with-stub
  ``Run `body` with `bin` ahead of the usual PATH, so the stub stands in for
  the filter program while the stub itself can still reach its own tools.``
  [bin & body]
  (with-syms [$previous $bin]
    ~(let [,$previous (os/getenv "PATH")
           ,$bin ,bin]
       (defer (os/setenv "PATH" ,$previous)
         (os/setenv "PATH" (string ,$bin ":" ,$previous))
         ,;body))))

(defmacro- without-filter-program
  ``Run `body` with a PATH that holds no filter program at all, using `dir` to
  hold the empty directory that stands in for one.``
  [dir & body]
  (with-syms [$previous $empty]
    ~(let [,$previous (os/getenv "PATH")
           ,$empty (path/join ,dir "empty")]
       (sh/create-dirs ,$empty)
       (defer (os/setenv "PATH" ,$previous)
         (os/setenv "PATH" ,$empty)
         ,;body))))

(defn- error-message
  "Return the error a thunk raises as a string, or nil when it raises none."
  [thunk]
  (try (do (thunk) nil) ([err] (string err))))

# Filters take and answer with decoded JSON, as read-list-entries has it.
(def entries
  @[@{"path" "a" "ssh_url" "git@example.com:a.git"}
    @{"path" "b" "ssh_url" "git@example.com:b.git"}])

(defn- large-entries
  "A list far too large to sit in a pipe buffer."
  []
  (seq [index :range [0 20000]]
    @{"path" (string "repo-" index) "ssh_url" "u"}))

(defn- paths
  "The paths in a filter's answer, so assertions read as plain lists."
  [answer]
  (map (fn [repository] (repository "path")) answer))

# --- validate-registry ----------------------------------------------------

(assert-error "the filter registry must be a dictionary"
              (named-filters/validate-registry []))
(assert-error "a filter needs an expression"
              (named-filters/validate-registry {"active" 1}))
(assert-error "a filter expression must not be empty"
              (named-filters/validate-registry {"active" ""}))
(assert-no-error "a filter names an expression"
                 (named-filters/validate-registry {"active" "[?schedules]"}))
(assert-no-error "a filter can say it is JMESPath or a shell command"
                 (named-filters/validate-registry {"a" {:jp "[?a]"} "b" {:sh "true"}}))
(assert-error "a filter dictionary needs :jp, :sh or :janet"
              (named-filters/validate-registry {"a" {}}))
(assert-error "a filter dictionary cannot be both"
              (named-filters/validate-registry {"a" {:jp "[?a]" :sh "true"}}))
(assert-error "a filter dictionary rejects other keys"
              (named-filters/validate-registry {"a" {:sh "true" :other 1}}))
(assert-error "a shell filter must not be empty"
              (named-filters/validate-registry {"a" {:sh ""}}))
(assert-error "a filter name must not contain a colon"
              (named-filters/validate-registry {"a:b" "[?a]"}))
(assert-error "a JMESPath filter must be a string"
              (named-filters/validate-registry {"a" {:jp 1}}))
(assert-no-error "a filter of either kind can have a :doc"
                 (named-filters/validate-registry {"a" {:jp "[?a]" :doc "Has a."}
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
    {"a" "[?a]" "b" {:jp "[?b]"} "c" {:sh "true"}}))

(assert (and (named-filters/list-filter? kinds-registry "a")
             (named-filters/list-filter? kinds-registry "b"))
        "a string and a :jp entry are list filters")
(assert (not (named-filters/list-filter? kinds-registry "c"))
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
(assert (deep= {"a" "[?a]" "b" "[?b]" "c" "true"}
               (named-filters/descriptions kinds-registry))
        "each name is described by its expression or command")
(assert (deep= {"a" "Has a." "b" "Always." "c" "true"}
               (named-filters/descriptions
                 {"a" {:jp "[?a]" :doc "Has a."} "b" {:sh "true" :doc "Always."} "c" {:sh "true"}}))
        "a :doc describes the filter in place of the expression or command")
(assert (= "[?a]" (named-filters/checkout-filter-command
                    {"a" {:sh "[?a]" :doc "Has a."}} "a"))
        "a :doc does not change what the filter stands for")
(assert (empty? (named-filters/filter-names {})) "an empty registry has no names")

(def documented-registry
  (named-filters/validate-registry
    {"long-name" {:jp "[?a]" :doc "Has a."} "b" {:sh "true" :doc "Always."} "c" "[?c]"}))
(assert (= "Has a." (named-filters/doc-of documented-registry "long-name"))
        "a filter has the :doc it was given")
(assert (nil? (named-filters/doc-of documented-registry "c"))
        "a string entry has no :doc")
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
                 (named-filters/require-list-filters kinds-registry ["a" "b"] ":checkout-defaults"))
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

# --- narrow ---------------------------------------------------------------

(def narrow-registry
  (named-filters/validate-registry {"row" "[?row]" "cli" {:jp "[?cli]"} "c" {:sh "true"}}))

(with-fixture dir
  (without-filter-program dir
                          (assert (= entries (named-filters/narrow narrow-registry entries (steps) (steps)))
                                  "naming no filter needs no filter program")))

(with-fixture dir
  (def log (path/join dir "expressions"))
  (with-stub (stub-filter dir (string `printf '%s\n' "$2" >> ` log "\necho '[]'"))
    (named-filters/narrow narrow-registry entries (steps "row") (steps "cli"))
    (assert (deep= @["[?row]" "[?cli]"]
                   (string/split "\n" (string/trimr (slurp log))))
            "a row's filters narrow first, then those named with -f")))

(with-fixture dir
  (with-stub (stub-filter dir "echo boom >&2" 1)
    (def own (error-message
               (fn [] (named-filters/narrow narrow-registry entries (steps "row") (steps)))))
    (assert (and (string/find `filter "row" failed` own)
                 (not (string/find "applied to every configured list" own)))
            "a row's own filter fails without the hint")
    (def named (error-message
                 (fn [] (named-filters/narrow narrow-registry entries (steps) (steps "cli")))))
    (assert (and (string/find `filter "cli" failed` named)
                 (string/find "applied to every configured list" named))
            "a filter named with -f fails with the hint")))

# --- apply-filter ---------------------------------------------------------

(with-fixture dir
  (with-stub (stub-filter dir `echo '[{"path":"a","ssh_url":"git@example.com:a.git"}]'`)
    (def kept (named-filters/apply-filter entries "keep-a" "[?path=='a']"))
    (assert (indexed? kept) "a filter answers with the decoded JSON it wrote")
    (assert (deep= (paths kept) @["a"])
            "a filter narrows the list to what it selected")))

# The list arrives on standard input as JSON.
(with-fixture dir
  (def copy (path/join dir "handed-over"))
  (with-stub (stub-filter dir (string `cat > ` copy "\necho '[]'"))
    (named-filters/apply-filter entries "any" "@")
    (assert (deep= entries (json/decode (slurp copy)))
            "a filter is handed the list it was given")))

(with-fixture dir
  (with-stub (stub-filter dir "echo null")
    # An expression that is not a filter succeeds and answers null, which
    # would otherwise select nothing without saying why.
    (assert (string/find "did not select an array of repositories"
                         (error-message (fn [] (named-filters/apply-filter entries "bare" "path"))))
            "null output is refused rather than read as an empty selection")))

(with-fixture dir
  (with-stub (stub-filter dir "echo 'SyntaxError: Incomplete expression' >&2" 1)
    (def message (error-message (fn [] (named-filters/apply-filter entries "broken" "[?"))))
    (assert (string/find `filter "broken" failed` message)
            "a failing filter is named in the error")
    (assert (string/find "SyntaxError" message)
            "a failing filter carries what it reported")))

(with-fixture dir
  (with-stub (stub-filter dir "echo 'not json'")
    (assert (string/find "produced unreadable output"
                         (error-message (fn [] (named-filters/apply-filter entries "odd" "@"))))
            "output that is not JSON is refused with the filter named")))

# A filter that rejects its expression answers at once without reading the
# list. A large list must not turn that into a broken pipe that kills herd
# before it can report what the filter said.
(with-fixture dir
  (with-stub (stub-filter dir "echo 'SyntaxError: Incomplete expression' >&2" 1)
    (assert (string/find "SyntaxError"
                         (error-message
                           (fn [] (named-filters/apply-filter (large-entries) "broken" "[?"))))
            "a filter that never reads a large list still reports why")))

(with-fixture dir
  (with-stub (stub-filter dir "echo '[]'")
    (assert (empty? (paths (named-filters/apply-filter (large-entries) "big" "[?false]")))
            "a list too large for a pipe buffer is filtered all the same")))

(with-fixture dir
  (without-filter-program dir
                          (assert (string/find (string "needs " named-filters/filter-executable " on PATH")
                                               (error-message (fn [] (named-filters/apply-filter entries "any" "@"))))
                                  "a missing filter program is reported against the filter")))

# The list is held in a file with no name, handed over as standard input.
# That it is a regular file and not a pipe is the whole point: a filter that
# answers without reading cannot then break a pipe herd is still writing to.
(with-fixture dir
  (def kind (path/join dir "kind"))
  (with-stub (stub-filter dir
                          (string `if [ -p /dev/stdin ]; then echo pipe > ` kind
                                  `; else echo file > ` kind "; fi\n"
                                  "echo '[]'"))
    (named-filters/apply-filter entries "any" "@")
    (assert (= "file" (string/trimr (slurp kind)))
            "the filter reads a regular file, never a pipe")))

# Nothing is left for another user on the machine to find. tmpfile(3) uses
# /tmp whatever TMPDIR says, so both are worth looking at. The shape looked
# for is the one every named revision of this wrote: herd-filter-<id>.json,
# which the fixture directories above deliberately do not match.
(with-fixture dir
  (with-stub (stub-filter dir "echo '[]'")
    (named-filters/apply-filter entries "any" "@")
    (named-filters/apply-filter (large-entries) "any" "@")
    (each place (distinct ["/tmp" (os/getenv "TMPDIR" "/tmp")])
      (assert (empty? (filter (fn [name] (and (string/has-prefix? "herd-filter-" name)
                                              (string/has-suffix? ".json" name)))
                              (os/dir place)))
              (string "filtering leaves no input file in " place)))))

# A null is a value of the list, not a missing field, so keys(@) and
# length(@) see it.
(with-fixture dir
  (def copy (path/join dir "handed-over"))
  (with-stub (stub-filter dir (string `cat > ` copy "\necho '[]'"))
    (named-filters/apply-filter @[@{"path" "a" "note" :null}] "any" "@")
    (assert (= :null (get-in (json/decode (slurp copy)) [0 "note"]))
            "a null reaches the filter as a null")))

# Decoded JSON can hold what JSON cannot write: a number too large for a
# double, and a string that is not valid UTF-8. The filter is named, as the
# encoder's own error says nothing of where it was.
(each [what value] [["number" math/inf] ["string" (string "x" "\xff")]]
  (with-fixture dir
    (with-stub (stub-filter dir "echo '[]'")
      (assert (string/find `filter "odd" cannot be given the list: encode error`
                           (error-message
                             (fn [] (named-filters/apply-filter @[@{"path" "a" "n" value}] "odd" "@"))))
              (string "a list with such a " what " is refused with the filter named")))))

# --- filter-entries -------------------------------------------------------

(with-fixture dir
  (without-filter-program dir
                          # Naming no filter must not reach for the program at all, so an
                          # unfiltered herd needs nothing installed.
                          (assert (= entries (named-filters/apply-filters entries (steps) {}))
                                  "naming no filter hands the source back untouched")))

(with-fixture dir
  (def log (path/join dir "expressions"))
  (with-stub (stub-filter dir (string `printf '%s\n' "$2" >> ` log "\necho '[]'"))
    (named-filters/apply-filters entries (steps "first" "second")
                                 {"first" "[?a]" "second" "[?b]"})
    (assert (deep= @["[?a]" "[?b]"]
                   (string/split "\n" (string/trimr (slurp log))))
            "each named filter runs in turn, in the order named")))

# Filters pipe into one another: what one kept is all the next one sees. The
# stub always answers with a single entry, so the second filter has to be
# handed a shorter list than the first was.
(with-fixture dir
  (def sizes (path/join dir "sizes"))
  (with-stub (stub-filter dir
                          (string `wc -c >> ` sizes "\n"
                                  `echo '[{"path":"a","ssh_url":"u"}]'`))
    (def kept (named-filters/apply-filters entries (steps "first" "second")
                                           {"first" "@" "second" "@"}))
    # BSD wc puts spaces before the count, and scan-number does not take them.
    (def logged (map |(scan-number (string/trim $))
                     (string/split "\n" (string/trimr (slurp sizes)))))
    (assert (= 2 (length logged)) "both filters ran")
    (assert (< (logged 1) (logged 0))
            "each filter narrows what the next one is given")
    (assert (deep= @["a"] (paths kept))
            "the narrowed list is what comes back")))

# A filter a row named was aimed at that row's own file, so a failure there
# needs no explaining. One named with -f met a list nobody paired it with,
# which is the surprise worth a word.
(with-fixture dir
  (with-stub (stub-filter dir "echo 'Invalid type for: <nil>' >&2" 1)
    (def named (error-message
                 (fn [] (named-filters/apply-filter entries "cli" "@" named-filters/command-filter-hint))))
    (assert (string/find "applied to every configured list" named)
            "a filter named on the command line explains itself")
    (assert (string/find "Invalid type" named)
            "and still carries what the filter reported")
    (def own (error-message (fn [] (named-filters/apply-filter entries "row" "@"))))
    (assert (string/find "Invalid type" own)
            "a row's own filter reports what the filter said")
    (assert (not (string/find "applied to every configured list" own))
            "and is not lectured about where it was named")))

# The hint reaches whichever filter in a chain fails, not just the first.
(with-fixture dir
  (with-stub (stub-filter dir
                          (string `case "$2" in ok) echo '[]';; *) echo boom >&2; exit 1;; esac`))
    (def message (error-message
                   (fn [] (named-filters/apply-filters entries (steps "first" "second")
                                                       {"first" "ok" "second" "no"}
                                                       named-filters/command-filter-hint))))
    (assert (string/find `filter "second" failed` message)
            "the failing filter in the chain is the one named")
    (assert (string/find "applied to every configured list" message)
            "and the hint travels the whole chain")))

# --- read-repository-list ----------------------------------------------------------

# This stub answers with the expression it was handed, so a filter here is
# simply the list it yields. What is being tested is which entries reach
# which anchor, not JMESPath.
(defn- answering-stub
  "A stub whose answer is the expression itself."
  [dir]
  (stub-filter dir `printf '%s' "$2"`))

# A generated list may carry more than herd needs, and more than herd would
# accept: the third entry here is not a repository at all.
(def listing
  (string `[{"path": "a", "ssh_url": "git@example.com:a.git"},`
          ` {"path": "b", "ssh_url": "git@example.com:b.git"},`
          ` {"note": "not a repository at all"}]`))

(def answers
  {"first" `[{"path": "a", "ssh_url": "git@example.com:a.git"}]`
   "second" `[{"path": "b", "ssh_url": "git@example.com:b.git"}]`
   "none" "[]"})

(with-fixture dir
  (def config (path/join dir "repos.json"))
  (def src (path/join dir "src"))
  (def vendor (path/join dir "vendor"))
  (spit config listing)
  (with-stub (answering-stub dir)
    (assert (deep= @[(path/join src "a")]
                   (map (fn [repository] (repository :path))
                        (config/read-repository-list config
                                                     @[{:anchor src :use-filters ["first"]}]
                                                     answers)))
            "a row's filter narrows what its file contributes")

    (assert (deep= @[(path/join src "a")]
                   (map (fn [repository] (repository :path))
                        (config/read-repository-list
                          config
                          @[{:anchor src
                             :use-filters ["prefixed"]
                             :strip-components 1}]
                          {"prefixed"
                           `[{"path": "org/a", "ssh_url": "u"}]`})))
            "a row strips paths produced by its filter")

    # Reading the same file unfiltered fails on the third entry, so only
    # what a filter kept can have been validated above.
    (assert (string/find "needs a string"
                         (error-message
                           (fn [] (config/read-repository-list config @[{:anchor src}] answers))))
            "an entry no filter removed still has to be a repository")

    (assert (deep= @[(path/join src "a") (path/join vendor "b")]
                   (map (fn [repository] (repository :path))
                        (config/read-repository-list config
                                                     @[{:anchor src :use-filters ["first"]}
                                                       {:anchor vendor :use-filters ["second"]}]
                                                     answers)))
            "two rows take different parts of one file")

    (assert (empty? (config/read-repository-list config
                                                 @[{:anchor src :use-filters ["first"]}]
                                                 answers
                                                 (steps "none")))
            "a command-line filter narrows what the row already kept")))

# Which filter a name came from decides whether the failure explains itself,
# and read-repository-list is where that distinction is actually drawn.
(with-fixture dir
  (def config (path/join dir "repos.json"))
  (def src (path/join dir "src"))
  (def answers {"good" "ok" "bad" "no"})
  (spit config `[{"path": "a", "ssh_url": "git@example.com:a.git"}]`)
  # Only "ok" succeeds; anything else fails the way a field a list does not
  # carry fails.
  (with-stub (stub-filter dir
                          (string `case "$2" in ok) echo '[]';; *) echo boom >&2; exit 1;; esac`))
    (def from-command
      (error-message (fn [] (config/read-repository-list config @[{:anchor src}] answers (steps "bad")))))
    (assert (string/find "applied to every configured list" from-command)
            "a filter named with -f explains why it reached this list")

    (def from-row
      (error-message
        (fn [] (config/read-repository-list config @[{:anchor src :use-filters ["bad"]}] answers))))
    (assert (string/find "boom" from-row)
            "a row's own filter still reports what the filter said")
    (assert (not (string/find "applied to every configured list" from-row))
            "but is not explained, having been aimed at this list")

    # A row's filters run before the command line's, so a row filter that
    # fails is reported even when a command-line filter is also named.
    (def both
      (error-message
        (fn [] (config/read-repository-list config @[{:anchor src :use-filters ["bad"]}]
                                            answers (steps "good")))))
    (assert (not (string/find "applied to every configured list" both))
            "the row's filter fails first, and speaks for itself")))

# Rows sharing a filter chain share the work, which means the chain has to
# identify itself exactly. Joining names into one string cannot: a name is an
# arbitrary string, so any separator can appear inside one and two different
# chains can spell the same key. The second row would then be handed the
# first row's repositories and resolve them under its own anchor.
(with-fixture dir
  (def config (path/join dir "repos.json"))
  (def one (path/join dir "one"))
  (def two (path/join dir "two"))
  (def answers {"a\0b" `[{"path": "x", "ssh_url": "git@example.com:x.git"}]`
                "a" `[{"path": "y", "ssh_url": "git@example.com:y.git"}]`
                "b" `[{"path": "y", "ssh_url": "git@example.com:y.git"}]`})
  (spit config `[{"path": "x", "ssh_url": "git@example.com:x.git"}]`)
  (with-stub (answering-stub dir)
    (def repositories
      (config/read-repository-list config
                                   @[{:anchor one :use-filters ["a\0b"]}
                                     {:anchor two :use-filters ["a" "b"]}]
                                   answers))
    (assert (deep= @[(path/join one "x") (path/join two "y")]
                   (map (fn [repository] (repository :path)) repositories))
            "chains that merely spell alike are kept apart")))

# Keying on the chain still has to share the work it was there to share: two
# rows filtering alike differ only in where they land, so the filter runs once.
(with-fixture dir
  (def config (path/join dir "repos.json"))
  (def runs (path/join dir "runs"))
  (def one (path/join dir "one"))
  (def two (path/join dir "two"))
  (def three (path/join dir "three"))
  (spit config `[{"path": "r", "ssh_url": "git@example.com:r.git"}]`)
  (with-stub (stub-filter dir
                          (string `printf 'x' >> ` runs "\n"
                                  `printf '%s' "$2"`))
    (def answer `[{"path": "r", "ssh_url": "git@example.com:r.git"}]`)
    (def repositories
      (config/read-repository-list config
                                   @[{:anchor one :use-filters ["same"]}
                                     {:anchor two :use-filters ["same"]}
                                     {:anchor three :use-filters ["other"]}]
                                   {"same" answer "other" answer}))
    (assert (= 3 (length repositories)) "every row still contributes its checkout")
    (assert (= 2 (length (slurp runs)))
            "the shared chain is filtered once, the distinct one again")))

# Order matters, which is why the documentation says pipeline and not
# intersection. Two filter expressions commute, so naming them either way
# round selects the same repositories. A slice does not: taking the first
# entry of the active ones is not taking the active ones of the first entry.
(when (process/find-executable named-filters/filter-executable)
  (let [listing
        @[@{"path" "one" "ssh_url" "u" "active" false "tier" 1}
          @{"path" "two" "ssh_url" "u" "active" true "tier" 1}]
        filters {"active" "[?active]" "tier" "[?tier == `1`]" "first" "[0:1]"}
        selected (fn [& items] (paths (named-filters/apply-filters listing (steps ;items) filters)))]
    (assert (deep= (selected "active" "tier") (selected "tier" "active"))
            "filter expressions commute, so naming them either way round agrees")
    (assert (deep= @["two"] (selected "active" "first"))
            "the first of the active repositories is the active one")
    (assert (empty? (selected "first" "active"))
            "while the first repository of the list is not active at all")
    (assert (deep= @["one"] (selected (exclude "active")))
            "an excluded filter keeps what the filter leaves out")
    (assert (deep= @["two"] (selected (exclude "first")))
            "excluding a slice keeps all but what the slice takes")
    (assert (empty? (selected "active" (exclude "tier")))
            "an excluded filter narrows what the one before it kept")
    (assert (deep= @["one"] (selected (exclude "active") (exclude "active")))
            "excluding twice leaves out nothing the first exclusion kept")))

# Entries are compared by value, so an entry the filter wrote out again with
# its keys in another order still removes the entry it came from.
(with-fixture dir
  (def listing
    @[@{"path" "one" "ssh_url" "u"}
      @{"path" "two" "ssh_url" "u" "note" `a "quoted", [b]`}])
  (with-stub (stub-filter dir
                          `printf '%s' '[{"ssh_url":"u","note":"a \"quoted\", [b]","path":"two"}]'`)
    (assert (deep= @["one"]
                   (paths (named-filters/apply-filters listing (steps (exclude "any")) {"any" "@"})))
            "a reformatted answer removes its entry")))

# Entries are compared by path and clone URL, so a projection that keeps
# them excludes what it selected, whichever spelling of the URL it gives.
(with-fixture dir
  (def listing
    @[@{"path" "one" "ssh_url" "u1" "tier" 1}
      @{"path" "two" "ssh_url" "u2" "tier" 2}])
  (with-stub (stub-filter dir `printf '%s' '[{"path":"two","clone_url":"u2"}]'`)
    (assert (deep= @["one"]
                   (paths (named-filters/apply-filters listing (steps (exclude "any")) {"any" "@"})))
            "a projection that keeps the path and the URL excludes its entries")))

# An entry with both spellings is compared by the URL that is used to clone.
(with-fixture dir
  (with-stub (stub-filter dir `printf '%s' '[{"path":"a","clone_url":"c"}]'`)
    (assert (empty? (named-filters/apply-filters
                      @[@{"path" "a" "clone_url" "c" "ssh_url" "s"}]
                      (steps (exclude "any")) {"any" "@"}))
            "clone_url wins over ssh_url when entries are compared")))

# Entries with the same path and URL are one repository, so all of them go.
(with-fixture dir
  (with-stub (stub-filter dir `printf '%s' '[{"path":"a","clone_url":"u","n":1}]'`)
    (assert (empty? (named-filters/apply-filters
                      @[@{"path" "a" "clone_url" "u" "n" 1}
                        @{"path" "a" "clone_url" "u" "n" 2}]
                      (steps (exclude "any")) {"any" "@"}))
            "every entry with a matched path and URL is left out")))

# An entry of the list without a path and URL cannot be matched, so it stays.
(with-fixture dir
  (with-stub (stub-filter dir `printf '%s' '[{"path":"a","clone_url":"u"}]'`)
    (assert (deep= @[@{"kind" "group"}]
                   (named-filters/apply-filters
                     @[@{"kind" "group"} @{"path" "a" "clone_url" "u"}]
                     (steps (exclude "any")) {"any" "@"}))
            "an entry that is not a repository is kept")))

# What the filter answered with must have a path and URL to compare by.
(each answer [`["a"]` `[{"path":"a"}]` `[{"path":"a","clone_url":1,"ssh_url":"u"}]`]
  (with-fixture dir
    (with-stub (stub-filter dir (string `printf '%s' '` answer `'`))
      (assert (string/find "which an exclusion needs to compare entries"
                           (error-message
                             (fn [] (named-filters/apply-filters @[@{"path" "a" "clone_url" "u"}]
                                                                 (steps (exclude "any")) {"any" "@"}))))
              (string "an answer of " answer " is refused")))))

(with-fixture dir
  (with-stub (stub-filter dir `printf '%s' '[]'`)
    (assert (string/find "can only be excluded from an array"
                         (error-message
                           (fn [] (named-filters/apply-filters @{"a" 1} (steps (exclude "any"))
                                                               {"any" "@"}))))
            "there is nothing to exclude from where the list is not an array")))

# --- against the real filter program --------------------------------------

# Guarded, so the suite does not require the program to be installed.
(when (process/find-executable named-filters/filter-executable)
  (with-fixture dir
    (def config (path/join dir "repos.json"))
    (def src (path/join dir "src"))
    (spit config
          (string `[{"path": "a", "ssh_url": "git@example.com:a.git",`
                  ` "schedules": [{"name": "nightly-1"}]},`
                  ` {"path": "b", "ssh_url": "git@example.com:b.git",`
                  ` "schedules": []}]`))
    (def filters
      {"active" "[?schedules[?starts_with(name, 'nightly-')]]"
       "none" "[?path=='absent']"})
    (assert (deep= @[(path/join src "a")]
                   (map (fn [repository] (repository :path))
                        (config/read-repository-list config
                                                     @[{:anchor src :use-filters ["active"]}]
                                                     filters)))
            "a real JMESPath expression selects by a field herd knows nothing of")
    (assert (empty? (config/read-repository-list config @[{:anchor src}] filters (steps "none")))
            "and an expression matching nothing selects nothing")))

# --- Janet filters --------------------------------------------------------

(def janet-registry
  (named-filters/validate-registry
    {"a-only" {:janet `(fn [entry] (= "a" (entry "path")))`}
     "bad" {:janet "(fn [entry"}
     "two" {:janet "(fn [e] true) 1"}
     "value" {:janet "42"}
     "boom" {:janet `(fn [entry] (error "boom"))`}}))

(assert (named-filters/list-filter? janet-registry "a-only")
        "a :janet entry is a list filter")
(assert (not (named-filters/needs-program? janet-registry (steps "a-only")))
        "a Janet filter needs no filter program")

(with-fixture dir
  (without-filter-program dir
                          (assert (deep= @["a"]
                                         (paths (named-filters/narrow janet-registry entries (steps "a-only") (steps))))
                                  "a Janet filter keeps the entries its function accepts")
                          (assert (deep= @["b"]
                                         (paths (named-filters/narrow janet-registry entries (steps) (steps (exclude "a-only")))))
                                  "an exclusion keeps the others")))

(each [name text] [["bad" "not valid Janet"] ["two" "did not evaluate to a function"]
                   ["value" "did not evaluate to a function"]
                   ["boom" "boom"]]
  (def message
    (error-message (fn [] (named-filters/narrow janet-registry entries (steps name) (steps)))))
  (assert (and message (string/find text message))
          (string "a broken Janet filter reports: " text)))

# --- the filters file -----------------------------------------------------

(with-fixture dir
  (assert (deep= {} (named-filters/discover dir))
          "a directory without the filters file has no filters")
  (spit (path/join dir named-filters/filters-file-name)
        (string "(define-filter only-a\n  \"Keep a.\\nMore.\"\n  [entry]\n  (= \"a\" (entry \"path\")))\n"
                "(define-filter all [entry] true)\n"
                "(defn filter-other [entry] true)\n"
                "(defn helper [entry] true)\n"))
  (def found (named-filters/discover dir))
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

(end-suite)
