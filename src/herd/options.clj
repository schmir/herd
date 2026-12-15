; The options of the herd command line, each declared once.
(ns herd.options)

(def- help
  {:name "help" :short "h" :kind :flag :help "Show this help message."})

(def- at
  {:name "at"
   :short "C"
   :kind :option
   :value-name "PATH"
   :default-desc "the current directory"
   :help "Select repositories using PATH as the working location."})

(def- all-anchors
  {:name "all-anchors"
   :short "a"
   :kind :flag
   :help "Consider repositories from every configuration anchor."})

(def- filter-option
  {:name "filter"
   :short "f"
   :kind :accumulate
   :value-name "NAME"
   :help "Select only repositories kept by the named filter."})

(def- exclude-option
  {:name "exclude"
   :short "x"
   :kind :accumulate
   :value-name "NAME"
   :help "Leave out repositories kept by the named filter."})

(def- jobs
  {:name "jobs"
   :short "j"
   :kind :option
   :value-name "N"
   :help "Run at most N repository operations at the same time."})

(def- limit
  {:name "limit"
   :short "n"
   :kind :option
   :value-name "N"
   :help "Stop after the command has run in N repositories."})

(def- sample
  {:name "sample"
   :kind :option
   :value-name "PERCENT"
   :help "Select repositories by clone URL hash: the first PERCENT%, or LOW:HIGH%."})

(def- show-output
  {:name "show-output"
   :kind :option
   :value-name "WHEN"
   :help "Show command output: never, on-failure, on-success, or always."})

(def- pager
  [{:name "pager"
    :short "p"
    :kind :flag
    :help "Show the results through the pager on a terminal, once the run is over."}
   {:name "no-pager"
    :short "P"
    :kind :flag
    :help "Print the results as they arrive, without the pager."}])

(def- tree-no-pager
  {:name "no-pager"
   :short "P"
   :kind :flag
   :help "Print the tree without the pager."})

(def- dirty
  {:name "dirty"
   :kind :flag
   :help "Select only repositories with uncommitted changes."})

(def- clean
  {:name "clean"
   :kind :flag
   :help "Select only checked-out repositories without uncommitted changes."})

(def- list-only
  [{:name "ok"
    :kind :flag
    :help "Print configured repositories that are on disk."}
   {:name "not-ok"
    :kind :flag
    :help "Print configured repositories that are not ok, e.g. missing or blocked."}
   {:name "extra"
    :kind :flag
    :help "Print repositories on disk that no configuration defines."}
   {:name "tree"
    :short "t"
    :kind :flag
    :help "Print the selected repositories as a tree."}
   tree-no-pager
   {:name "max-depth"
    :kind :option
    :value-name "N"
    :help "Discover extra repositories at most N directories below the path."}
   {:name "hidden"
    :kind :flag
    :help "Include hidden directories when discovering extra repositories."}
   {:name "follow-links"
    :kind :flag
    :help "Follow symbolic links when discovering extra repositories."}])

(def- list-repositories
  {:name "repositories"
   :short "r"
   :kind :flag
   :help "List the repositories."})

(def top-level
  "The options of bare herd."
  [help
   {:name "config"
    :short "c"
    :kind :option
    :value-name "PATH"
    :help (str "Read the configuration from PATH, a directory or a settings "
               "file, in place of HERD_CONFIG.")
    :summary "Read the configuration from PATH."}
   {:name "version"
    :short "V"
    :kind :flag
    :help "Show the version and exit."}
   {:name "licenses"
    :kind :flag
    :help "Show the licenses of herd and of the code it contains, and exit."}])

(defn for-command
  "The options `command` takes, in the order its help lists them. A command
  the configuration defines runs a command in each repository, so anything
  that is not built in takes what herd run does apart from the command."
  [command]
  (let [selecting [at all-anchors filter-option exclude-option help]]
    (case command
      "clone" (conj selecting show-output jobs)
      "list" (into (conj selecting sample) (concat list-only [dirty clean]))
      "completions" [help]
      "self-update" [help]
      "tree" [help list-repositories tree-no-pager]
      (into (conj selecting sample show-output) (concat pager [jobs limit dirty clean])))))
