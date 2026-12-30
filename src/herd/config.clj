; Reading the configuration directory into the repositories it describes.
(ns herd.config
  (:require [babashka.fs :as fs]
            [clojure.data.json :as json]
            [clojure.edn :as edn]
            [clojure.string :as string]
            [herd.builtin-filters :as builtin-filters]
            [herd.checkout :as checkout]
            [herd.named-filters :as named-filters]
            [herd.parallel :as parallel]
            [herd.process :as process]
            [herd.run :as run]
            [herd.util :as u]
            [herd.vcs :as vcs]))

(defn- default-config-directory
  "The configuration directory when HERD_CONFIG names none: the herd
  directory under XDG_CONFIG_HOME or HOME, or nil when neither is set."
  []
  (if-let [xdg (getenv "XDG_CONFIG_HOME")]
    (str (fs/path xdg "herd"))
    (when-let [home (getenv "HOME")]
      (str (fs/path home ".config" "herd")))))

(def settings-file-name
  "File in the configuration directory that holds the settings as EDN."
  "config.edn")

(def code-file-suffix
  "Ending of the Clojure file that goes with a settings file."
  ".clj")

(defn- code-file-of
  "The Clojure file that goes with the settings file `file`: config.edn goes
  with config.clj."
  [file]
  (str (fs/strip-ext file {:ext "edn"}) code-file-suffix))

(def repository-list-suffix ".json")

(defn discover-repository-lists
  "The repository lists in `directory`, sorted so the merge order is stable.
  A directory that is not there gives none. One that cannot be listed for
  another reason raises."
  [directory]
  (let [names (if directory
                (try (os/list-dir directory)
                     (catch e
                       (if (= :FileNotFound (:error e))
                         []
                         (u/fail (u/message e)))))
                [])]
    (sort (keep (fn [name]
                  (when (u/ends? name repository-list-suffix)
                    (let [file (str (fs/path directory name))]
                      (when (fs/regular-file? file) file))))
                names))))

(def checkout-row-keys
  "Keys that a checkout row can hold, apart from the repository options."
  #{:list :anchor :use-filters :strip-components})

(def- allowed-checkout-row-keys (into checkout-row-keys checkout/option-keys))
(def- allowed-checkout-default-keys (into #{:anchor :use-filters} checkout/option-keys))

(defn- reject-unknown-setting [where key known]
  (when-not (known key)
    (u/fail where " has an unknown setting " (u/describe key))))

(defn- home-anchor? [anchor]
  (or (= "~" anchor) (u/starts? anchor "~/")))

(defn- validate-anchor-setting
  "Validate an optional anchor as a non-empty string. :checkout-defaults may
  also hold false, which leaves a list that no row anchors without one."
  [settings where allow-none?]
  (let [anchor (get settings :anchor :unset)]
    (when-not (or (= :unset anchor) (and allow-none? (false? anchor)))
      (when-not (and (string? anchor) (not (empty? anchor)))
        (u/fail where " needs a non-empty :anchor" (if allow-none? " or false" ""))))
    ; Only a leading ~ or ~/ is expanded.
    (when (and (string? anchor) (u/starts? anchor "~") (not (home-anchor? anchor)))
      (u/fail where " has an :anchor " (u/describe anchor) ": ~USER is not expanded"))
    settings))

(defn- validate-filter-setting
  "Validate an optional :use-filters as a vector of filter names. A name that
  starts with ! keeps what that filter leaves out, as -x does."
  [settings where]
  (let [names (get settings :use-filters :unset)]
    (when-not (= :unset names)
      (when-not (sequential? names)
        (u/fail where " needs a vector of filter names in :use-filters"))
      (doseq [name names]
        (when-not (and (string? name) (not (empty? name)))
          (u/fail where
                  " names an invalid filter "
                  (u/describe name)
                  "; expected a non-empty string"))
        (when (= "!" name)
          (u/fail where
                  " names an invalid filter \"!\""
                  "; expected a filter name after \"!\""))))
    settings))

(defn- validate-strip-components-setting [settings where]
  (when (contains? settings :strip-components)
    (let [strip (:strip-components settings)]
      (when-not (or (nat-int? strip)
                    (and (string? strip) (u/ends? strip "/")))
        (u/fail where
                " needs a non-negative integer or a path ending in"
                " \"/\" in :strip-components"))))
  settings)

(defn validate-checkout-row
  "Validate one :checkouts row and return it. Each row must name a
  repository list or hold one inline."
  [checkout-row where]
  (when-not (map? checkout-row)
    (u/fail where " must be a map"))
  (doseq [key (keys checkout-row)]
    (reject-unknown-setting where key allowed-checkout-row-keys))
  (let [list-name (get checkout-row :list)]
    (when-not (or (and (string? list-name) (not (empty? list-name)))
                  (sequential? list-name))
      (u/fail where
              " needs a :list naming a repository list"
              " or holding a vector of repositories")))
  (validate-anchor-setting checkout-row where false)
  (validate-filter-setting checkout-row where)
  (validate-strip-components-setting checkout-row where)
  (checkout/validate-repository-options checkout-row where)
  checkout-row)

(defn validate-checkout-defaults [defaults]
  (when-not (map? defaults)
    (u/fail ":checkout-defaults must be a map"))
  (doseq [key (keys defaults)]
    (reject-unknown-setting ":checkout-defaults" key allowed-checkout-default-keys))
  (validate-anchor-setting defaults ":checkout-defaults" true)
  (validate-filter-setting defaults ":checkout-defaults")
  (checkout/validate-repository-options defaults ":checkout-defaults")
  defaults)

(defn parse-settings-file
  "The one settings value that `source` holds, or an empty one when it holds
  none. Several are a mistake."
  [source]
  (let [parsed (edn/read-all source)]
    (case (count parsed)
      0 {}
      1 (first parsed)
      (u/fail "expected one map of settings, but the file holds "
              (count parsed)
              " top-level values"))))

(defn- inline-list-label [index]
  (str ":checkouts row " index))

(def default-repository-settings
  "Repository settings used when the settings file is absent."
  {:checkout-defaults {}
   :checkouts []
   :filters {}
   :shell process/default-shell
   :file-name settings-file-name})

(defn- configured-shell [settings-file]
  (let [shell (get settings-file :shell process/default-shell)]
    (when-not (and (sequential? shell)
                   (not (empty? shell))
                   (every? (fn [word] (and (string? word) (not (empty? word)))) shell))
      (u/fail ":shell must be a non-empty vector of non-empty strings, like [\"bash\" \"-c\"]"))
    (vec shell)))

(defn configured-repository-settings
  "Validate repository settings. The checkout rows keep the order they were
  written in."
  [settings-file found]
  (when-not (map? settings-file)
    (u/fail "expected a map of settings"))
  (let [rows (get settings-file :checkouts [])]
    (when-not (sequential? rows)
      (u/fail ":checkouts must be a vector of rows"))
    (let [checkout-rows (into []
                              (map-indexed
                               (fn [index row]
                                 (validate-checkout-row row (str ":checkouts row " index))))
                              rows)
          written (named-filters/validate-registry (get settings-file :filters {}))
          found (or found {})]
      (doseq [name (sort (keys found))]
        (when (contains? written name)
          (u/fail "filter "
                  (u/describe name)
                  " is in :filters and defined with define-filter")))
      (let [filters (named-filters/check-uses (merge builtin-filters/registry written found))
            defaults (validate-checkout-defaults (get settings-file :checkout-defaults {}))]
        (named-filters/require-list-filters filters
                                            (get defaults :use-filters [])
                                            ":checkout-defaults")
        (doseq [[index checkout-row] (map-indexed vector checkout-rows)]
          (named-filters/require-list-filters
           filters
           (get checkout-row :use-filters [])
           (if (string? (:list checkout-row))
             (str ":checkouts row for " (u/describe (:list checkout-row)))
             (inline-list-label index))))
        {:checkout-defaults defaults
         :checkouts checkout-rows
         :filters filters
         :shell (configured-shell settings-file)}))))

(defn list-ignored?
  "Whether the list file `name` is left out because nothing places it."
  [settings name]
  (and (not (empty? (get settings :checkouts [])))
       (nil? (get-in settings [:checkout-defaults :anchor]))
       (not (some (fn [row] (= (:list row) name)) (get settings :checkouts [])))))

(defn checkout-rows-for-list
  "Merge each checkout row of `name` with the defaults. Return the defaults
  alone when none names the file, or nothing when list-ignored?."
  [settings name]
  (let [defaults (get settings :checkout-defaults {})
        matching (filter (fn [row] (= (:list row) name)) (get settings :checkouts []))]
    (cond
      (seq matching)
        (map (fn [row] (merge defaults row)) matching)
      (list-ignored? settings name)
        []
      :else
        [defaults])))

(defn- repository-options
  "Only the repository options set in `source`."
  [source]
  (into {}
        (keep (fn [key]
                (let [value (get source key)]
                  (when (some? value) [key value]))))
        checkout/option-keys))

(defn resolve-checkout-rows
  "Resolve each checkout row into a placement: its anchor resolved to a
  directory, with its repository options, filter and strip count. Relative
  anchors use HOME, and so does a missing anchor."
  [list-path checkout-rows]
  (let [name (fs/file-name list-path)]
    (mapv (fn [checkout-row]
            (let [anchor (get checkout-row :anchor)
                  resolved
                  (cond
                    (false? anchor)
                      (u/fail "cannot place " name ": the default anchor is disabled")
                    (nil? anchor)
                      (or (getenv "HOME") (u/fail "cannot place " name " without HOME"))
                    (fs/absolute? anchor)
                      (str (fs/normalize anchor))
                    :else
                      (if-let [home (getenv "HOME")]
                        (str (fs/normalize
                              (fs/absolutize
                               (fs/path home
                                        (if (home-anchor? anchor)
                                          (let [rest-text (u/triml-chars (subs anchor 1) "/")]
                                            (if (empty? rest-text) "." rest-text))
                                          anchor)))))
                        (u/fail "cannot resolve relative anchor for " name " without HOME")))]
              (merge (repository-options checkout-row)
                     {:path resolved
                      :use-filters (mapv named-filters/row-step (get checkout-row :use-filters []))
                      :strip-components (get checkout-row :strip-components 0)})))
          checkout-rows)))

(defn- non-empty-parts [path]
  (map str (fs/components path)))

(defn- strip-path-components [listed-path strip-count anchor]
  (if (zero? strip-count)
    listed-path
    (let [components (non-empty-parts (fs/normalize listed-path))]
      (when (>= strip-count (count components))
        (u/fail "the row anchored at "
                (u/describe anchor)
                " cannot strip "
                strip-count
                " components from path "
                (u/describe listed-path)
                "; no components remain"))
      (string/join "/" (drop strip-count components)))))

(defn- strip-path-prefix
  "`listed-path` without `prefix`, or nil when it does not start with it.
  The caller gives the prefix normalized too, so that it is normalized once
  per placement and not once per entry."
  [listed-path prefix normalized-prefix anchor]
  (let [normalized (str (fs/normalize listed-path))]
    (when (u/starts? normalized normalized-prefix)
      (let [rest-text (subs normalized (count normalized-prefix))]
        ; Only slashes left means no components.
        (when (empty? (string/replace rest-text "/" ""))
          (u/fail "the row anchored at "
                  (u/describe anchor)
                  " cannot strip prefix "
                  (u/describe prefix)
                  " from path "
                  (u/describe listed-path)
                  "; no components remain"))
        rest-text))))

(defn- strip-listed-path [listed-path strip normalized-strip anchor]
  (if (string? strip)
    (strip-path-prefix listed-path strip normalized-strip anchor)
    (strip-path-components listed-path strip anchor)))

(defn resolve-repository-paths
  "Resolve each entry once per placement, stripping its leading components
  and applying its repository options."
  [entries placements]
  (into []
        (mapcat
         (fn [placement]
           (let [anchor (:path placement)
                 strip (get placement :strip-components 0)
                 normalized-strip (when (string? strip)
                                    (str (fs/normalize strip) (when (u/ends? strip "/") "/")))
                 ; Apply options from least to most specific: defaults,
                 ; placement, entry.
                 placement-vcs (get placement :vcs (:vcs checkout/default-repository-options))
                 anchors [anchor]
                 ; An anchor is absolute and normal already, and so is most
                 ; of what a list names, so they need only be joined.
                 base (if (= "/" anchor) "" anchor)
                 resolve (fn [listed]
                           (if (or (u/starts? listed ".")
                                   (u/includes? listed "//")
                                   (u/includes? listed "/.")
                                   (u/ends? listed "/"))
                             (str (fs/normalize (fs/absolutize (fs/path anchor listed))))
                             (str base "/" listed)))]
             (keep (fn [entry]
                     (when-let [listed-path
                                (strip-listed-path (:path entry) strip normalized-strip anchor)]
                       (let [vcs-name (get entry :vcs placement-vcs)]
                         (assoc entry
                                :vcs (vcs/parse vcs-name)
                                :path (resolve listed-path)
                                ; The path beneath its anchor, for the commands
                                ; that run there to be told.
                                :anchored-path listed-path
                                :anchors anchors))))
                   entries))))
        placements))

(defn validate-repository-list
  "The repositories that the entries of a repository list, decoded with
  string keys, describe, or raise an error that describes their shape. Each
  has :path, :clone-url, :vcs when the entry sets it, and :entry, the entry
  with its URL as clone_url."
  [entries]
  (when-not (sequential? entries)
    (u/fail "expected a JSON array of repository objects"))
  (into
   []
   (map-indexed
    (fn [index entry]
      (when-not (map? entry)
        (u/fail "entry " index " is not a JSON object"))
      (let [listed-path (get entry "path")]
        (when-not (string? listed-path)
          (u/fail "entry " index " needs a string \"path\""))
        (when (empty? listed-path)
          (u/fail "entry " index " needs a non-empty \"path\""))
        (when (fs/absolute? listed-path)
          (u/fail "entry " index
                  " has an absolute \"path\"; write it"
                  " relative to its anchor"))
        (when (and (u/includes? listed-path "..") (some #{".."} (non-empty-parts listed-path)))
          (u/fail "entry " index " has a \"path\" with a \"..\" component"))
        (let [url-key (checkout/url-key entry)
              url (get entry url-key)]
          (when-not (string? url)
            (u/fail "entry " index " needs a string \"" url-key "\""))
          (when (empty? url)
            (u/fail "entry " index " needs a non-empty \"" url-key "\""))
          (let [spelled (assoc (apply dissoc entry checkout/url-keys) "clone_url" url)
                repository (cond-> {:path listed-path :clone-url url :entry spelled}
                             (contains? entry "vcs") (assoc :vcs (get entry "vcs")))]
            (checkout/validate-repository-options repository (str "entry " index) "\"vcs\""))))))
   entries))

(defn- json-from-edn
  "The EDN `value` as decoded JSON holds it: maps with string keys, vectors,
  and strings for keywords and symbols."
  [value]
  (cond
    (map? value)
      (into {} (map (fn [[k v]] [(if (keyword? k) (name k) (str k)) (json-from-edn v)])) value)
    (sequential? value)
      (mapv json-from-edn value)
    (keyword? value)
      (name value)
    (symbol? value)
      (str value)
    :else
      value))

(defn- inline-list-entries
  "The inline repository list `entries` as the decoded JSON of a file. A key
  written :clone-url becomes clone_url, the way the files spell it."
  [entries]
  (when-not (sequential? entries)
    (u/fail "expected a vector of repositories"))
  (into []
        (map-indexed
         (fn [index entry]
           (when-not (map? entry)
             (u/fail "entry " index " is not a map"))
           (doseq [key (keys entry)]
             (let [spelled (string/replace (if (keyword? key) (name key) (str key)) "-" "_")]
               (when (and (not= key :clone-url) (#{"ssh_url" "clone_url"} spelled))
                 (u/fail "entry " index " needs :clone-url, not " (u/describe key)))))
           (into {}
                 (map (fn [[k v]]
                        [(if (keyword? k) (string/replace (name k) "-" "_") (str k))
                         (json-from-edn v)]))
                 entry)))
        entries))

(defn- read-list-entries
  "Read one repository list. Return one record for each placement of the
  list, as {:placement :label :source :repositories :broken}. `load-entries`
  returns the list as decoded JSON, and is called only when a placement
  needs the entries. Only the entries that a filter kept are validated."
  [load-entries source list-label checkout-rows filters names]
  (let [selected (atom {})]
    (mapv (fn [placement]
            (let [chain (vec (concat [(:vcs placement)] (:use-filters placement) names))
                  kept (or (get @selected chain)
                           (let [computed (validate-repository-list
                                           (named-filters/narrow filters
                                                                 (load-entries)
                                                                 (:use-filters placement)
                                                                 names
                                                                 (:vcs placement)))]
                             (swap! selected assoc chain computed)
                             computed))]
              {:placement placement
               :label list-label
               :source source
               :repositories (resolve-repository-paths kept [placement])
               :broken nil}))
          (resolve-checkout-rows source checkout-rows))))

(defn- read-json [list-path]
  (let [text (try (slurp list-path) (catch e (u/fail (u/message e))))]
    (try (json/read-str text)
         (catch e (u/fail (u/message e))))))

(defn read-list-placements
  "Read the repository list in the file `list-path`, once and only when a
  placement needs its entries."
  [list-path checkout-rows filters names]
  (let [cache (atom nil)
        load-entries (fn []
                       (when (nil? @cache) (reset! cache {:entries (read-json list-path)}))
                       (:entries @cache))]
    (read-list-entries load-entries
                       list-path
                       (fs/file-name list-path)
                       checkout-rows
                       (or filters {})
                       (or names []))))

(defn read-inline-placements
  "Read the repository list held inline by a :checkouts row, which is
  `list-label` to errors. The row must have its defaults merged."
  [list-label checkout-row filters names]
  (let [entries (inline-list-entries (:list checkout-row))]
    (read-list-entries (fn [] entries)
                       list-label
                       list-label
                       [checkout-row]
                       (or filters {})
                       (or names []))))

(defn- parent-path
  "The directory that holds `repository-path`, without a trailing slash."
  [repository-path]
  (let [slash (string/last-index-of repository-path "/")]
    (when (and slash (pos? slash))
      (subs repository-path 0 slash))))

(defn reject-nested-repositories
  "Reject a repository whose path lies inside the path of another. `seen`
  maps each path to the :source that named it."
  [seen order]
  ; No repository path is shorter than the shortest, so neither is an
  ; ancestor that is one. The length of the parent is where its last slash
  ; is, so that is weighed before the parent is made.
  (let [shortest (if (empty? order) 0 (reduce min (map count order)))]
    (doseq [repository-path order]
      (loop [path repository-path]
        (let [slash (string/last-index-of path "/")]
          (when (and slash (pos? slash) (>= slash shortest))
            (let [ancestor (subs path 0 slash)]
              (when-let [outer (get seen ancestor)]
                (u/fail (:source (get seen repository-path))
                        " names " repository-path
                        ", which lies inside the repository " ancestor
                        " from " (:source outer)))
              (recur ancestor))))))))

(defn merge-repository-lists
  "Concatenate [list-path repositories] pairs into one repository list. Two
  files may name the same checkout only when they agree on the URL and on
  every repository option."
  [lists]
  (loop [lists (seq lists)
         repositories nil
         list-path nil
         seen {}
         order []
         merged []]
    (cond
      (seq repositories)
        (let [repository (first repositories)
              path (:path repository)
              previous (get seen path)]
          (if (nil? previous)
            (recur lists
                   (rest repositories)
                   list-path
                   (assoc seen
                          path
                          {:source list-path
                           :repository repository
                           :anchors (:anchors repository)
                           :index (count merged)})
                   (conj order path)
                   (conj merged repository))
            (let [known (:repository previous)
                  disagreement (first (filter (fn [key]
                                                (not= (get known key) (get repository key)))
                                              checkout/option-keys))
                  _ (cond
                      (not= (:clone-url known) (:clone-url repository))
                        (u/fail (:source previous)
                                " and "
                                  list-path
                                " disagree on the URL for "
                                  path)
                      disagreement
                        (u/fail (:source previous)
                                " and "
                                  list-path
                                " disagree on the "
                                  (name disagreement)
                                " for "
                                  path))
                  anchors (reduce (fn [found anchor]
                                    (if (some #{anchor} found) found (conj found anchor)))
                                  (:anchors previous)
                                  (:anchors repository))]
              (recur lists
                     (rest repositories)
                     list-path
                     (assoc-in seen [path :anchors] anchors)
                     order
                     (assoc-in merged [(:index previous) :anchors] anchors)))))

      (seq lists)
        (let [[next-path next-repositories] (first lists)]
          (recur (rest lists) (seq next-repositories) next-path seen order merged))

      :else
        (do (reject-nested-repositories seen order)
            merged))))

(defn- missing-list-placements
  "One broken placement record for each :checkouts row that reads a list
  file which is not among `list-paths`."
  [list-paths settings]
  (let [present (into #{} (map fs/file-name) list-paths)
        defaults (get settings :checkout-defaults {})]
    (vec (for [row (get settings :checkouts [])
               :let [list-name (:list row)]
               :when (and (string? list-name) (not (present list-name)))
               placement (resolve-checkout-rows list-name [(merge defaults row)])]
           {:placement placement
            :label list-name
            :source list-name
            :repositories []
            :broken {:kind :no-list-file
                     :message (str (get settings :file-name settings-file-name)
                                   ": :checkouts reads "
                                   (u/describe list-name)
                                   ", which is not in the configuration directory")}}))))

(defn inline-lists
  "[list-label row] for each :checkouts row that holds its list inline, with
  the defaults merged into the row."
  [settings]
  (let [defaults (get settings :checkout-defaults {})]
    (into []
          (keep-indexed (fn [index row]
                          (when (sequential? (:list row))
                            [(str (get settings :file-name settings-file-name)
                                  ": "
                                  (inline-list-label index))
                             (merge defaults row)])))
          (get settings :checkouts []))))

(defn load-placements
  "Read every repository list and return one record for each placement. The
  rows whose list file is missing come first, then the files in
  `list-paths`, then the lists held inline. Errors name the list they came
  from."
  [list-paths settings names]
  (let [settings (or settings default-repository-settings)
        filters (get settings :filters {})]
    (vec (concat
          (missing-list-placements list-paths settings)
          (mapcat (fn [list-path]
                    (try
                      (read-list-placements list-path
                                            (checkout-rows-for-list settings
                                                                    (fs/file-name list-path))
                                            filters
                                            names)
                      (catch e (u/fail list-path ": " (u/message e)))))
           list-paths)
          (mapcat (fn [[list-label row]]
                    (try
                      (read-inline-placements list-label row filters names)
                      (catch e (u/fail list-label ": " (u/message e)))))
           (inline-lists settings))))))

(defn- merge-placements [placements]
  (merge-repository-lists
   (map (fn [placement] [(:source placement) (:repositories placement)]) placements)))

(defn load-repository-catalog
  "Discover and load the repository configuration. The catalog keeps the
  directory and source paths for messages. :placements holds the records of
  load-placements, and :repositories is their merge."
  ([directory settings] (load-repository-catalog directory settings []))
  ([directory settings names]
   (let [list-paths (discover-repository-lists directory)
         placements (load-placements list-paths settings (or names []))]
     {:directory directory
      :repository-lists list-paths
      :inline-lists (map first (inline-lists settings))
      :placements placements
      :repositories (merge-placements placements)
      :broken (into []
                    (keep (fn [placement]
                            (when-let [broken (:broken placement)]
                              {:anchor (get-in placement [:placement :path])
                               :message (:message broken)})))
                    placements)})))

(defn- configured-jobs [settings-file]
  (when-not (map? settings-file)
    (u/fail "expected a map of settings"))
  (let [jobs (get settings-file :jobs parallel/default-jobs)]
    (when-not (parallel/jobs? jobs)
      (u/fail ":jobs must be a positive integer no greater than " parallel/max-jobs))
    jobs))

(def default-pager
  "The pager on a terminal, unless :pager says otherwise."
  "less -FXR")

(defn- configured-pager [settings-file]
  (let [pager (get settings-file :pager default-pager)]
    (when-not (or (false? pager) (and (string? pager) (not (empty? pager))))
      (u/fail ":pager must be a non-empty command string, or false for no pager"))
    pager))

(def- custom-command-keys
  #{:command :command-git :command-jj :description :show-output :pager})

(def- default-command-definitions
  "Custom commands that herd defines itself. A definition of the same name
  in :commands replaces one."
  {"diff" {:command-git "git diff --color=\"$HERD_COLOR\" HEAD \"$@\""
           :command-jj "jj diff --color=\"$HERD_COLOR\" \"$@\""
           :description "Show working copy changes in configured repositories beneath a path."
           :show-output "always"
           :pager true}
   "fetch" {:command-git "git fetch \"$@\""
            :command-jj "jj git fetch --color=\"$HERD_COLOR\" \"$@\""
            :description "Fetch Git remotes in configured repositories beneath a path."}})

(defn- command-from-definition
  "Validate one custom-command definition and return its :command,
  :description, :show-output and :pager."
  [command-name definition reserved]
  (when-not (and (string? command-name) (not (empty? command-name)))
    (u/fail "custom command names must be non-empty strings"))
  (let [fail (fn [& parts] (apply u/fail "custom command \"" command-name "\" " parts))]
    (when (reserved command-name)
      (fail "conflicts with a built-in command"))
    (when-not (map? definition)
      (fail "must be a map"))
    (doseq [key (keys definition)]
      (when-not (custom-command-keys key)
        (fail "has an unknown key " (u/describe key))))
    (let [command (get definition :command)
          command-git (get definition :command-git)
          command-jj (get definition :command-jj)
          chosen (if (some? command)
                   (do
                     (when-not (and (string? command) (not (empty? command)))
                       (fail "needs a non-empty string :command"))
                     (when (or (some? command-git) (some? command-jj))
                       (fail "cannot combine :command with VCS-specific commands"))
                     command)
                   (do
                     (when (and (nil? command-git) (nil? command-jj))
                       (fail "needs :command, :command-git, or :command-jj"))
                     (when-not (or (nil? command-git)
                                   (and (string? command-git) (not (empty? command-git))))
                       (fail "needs a non-empty string :command-git"))
                     (when-not (or (nil? command-jj)
                                   (and (string? command-jj) (not (empty? command-jj))))
                       (fail "needs a non-empty string :command-jj"))
                     (cond-> {}
                       command-git (assoc :command-git command-git)
                       command-jj (assoc :command-jj command-jj))))
          description (get definition :description)
          show-output (get definition :show-output run/default-show-output)
          pager (get definition :pager false)]
      (when-not (string? description)
        (fail "needs a string :description"))
      (try (run/require-show-output show-output)
           (catch e (fail "has an invalid :show-output; " (u/message e))))
      (when-not (boolean? pager)
        (fail "needs true or false for :pager"))
      {:command chosen :description description :show-output show-output :pager pager})))

(def- settings-keys
  #{:jobs :pager :shell :checkout-defaults :checkouts :filters :commands})

(defn prepare-settings
  "Validate the raw settings of config.edn and return {:settings :jobs
  :pager :commands}. `reserved` names the commands that a custom command may
  not replace."
  [settings-file reserved found]
  (let [jobs (configured-jobs settings-file)
        pager (configured-pager settings-file)
        reserved (set reserved)]
    (doseq [key (keys settings-file)]
      (reject-unknown-setting "the top level" key settings-keys))
    (let [settings (configured-repository-settings settings-file found)
          definitions (get settings-file :commands {})]
      (when-not (map? definitions)
        (u/fail ":commands must be a map"))
      {:settings settings
       :jobs jobs
       :pager pager
       :commands (into {}
                       (map (fn [[n d]] [n (command-from-definition n d reserved)]))
                       (merge default-command-definitions definitions))})))

(defn- named-location
  "The {:directory :settings-file} of the configuration `named`: a directory
  read as the configuration directory, or a settings file read in place of
  config.edn with the lists beside it. A name that ends in .clj names the
  settings file that goes with it."
  [named source]
  (let [target (str (fs/normalize (fs/absolutize named)))]
    (case (cond
            (fs/directory? target)
              :directory
            (fs/regular-file? target)
              :file
            (fs/exists? target)
              :other)
      :directory {:directory target
                  :settings-file (str (fs/path target settings-file-name))}
      :file {:directory (parent-path target)
             :settings-file (let [[base ext] (fs/split-ext target {:ext "clj"})]
                              (if ext (str base ".edn") target))}
      nil (u/fail source " names " target ", which does not exist")
      :other (u/fail source " names " target ", which is neither a file nor a directory"))))

(defn config-location
  "{:directory :settings-file}, as HERD_CONFIG names them, or the default
  directory. nil without one."
  []
  (if-let [named (not-empty (getenv "HERD_CONFIG"))]
    (named-location named "HERD_CONFIG")
    (when-let [directory (default-config-directory)]
      {:directory directory
       :settings-file (str (fs/path directory settings-file-name))})))

(defn use-config
  "Read the configuration `named` from now on, in place of HERD_CONFIG, as
  --config asks."
  [named]
  (when (empty? named)
    (u/fail "--config names no configuration"))
  (named-location named "--config")
  (os/setenv "HERD_CONFIG" (str (fs/normalize (fs/absolutize named)))))

(defn pin-config
  "Set HERD_CONFIG to the absolute path of the configuration in use, so a
  command, and a herd that it starts, finds the configuration herd reads."
  []
  (if-let [named (not-empty (getenv "HERD_CONFIG"))]
    (do (named-location named "HERD_CONFIG")
        (os/setenv "HERD_CONFIG" (str (fs/normalize (fs/absolutize named)))))
    (when-let [directory (default-config-directory)]
      (when (fs/directory? directory)
        (os/setenv "HERD_CONFIG" (str (fs/normalize (fs/absolutize directory))))))))

(defn config-directory []
  (:directory (config-location)))

(defn settings-file-path []
  (:settings-file (config-location)))

(defn load-settings
  "Read and validate the settings `file`, EDN. The Clojure file that goes
  with it defines filters with define-filter. If that file defines the
  function configure, herd calls it with the data of `file`, or an empty map
  without the file, and the settings are what it returns. Errors name the
  file that holds the settings."
  [file reserved]
  (let [data-file (when (and file (fs/exists? file)) file)
        _ (when (and data-file (not (fs/regular-file? data-file)))
            (u/fail data-file " is not a file"))
        code-file (when file
                    (let [candidate (code-file-of file)]
                      (when (fs/exists? candidate) candidate)))
        _ (when (and code-file (not (fs/regular-file? code-file)))
            (u/fail code-file " is not a file"))
        data (if data-file
               (try (parse-settings-file (slurp data-file))
                    (catch e (u/fail data-file ": " (u/message e))))
               {})
        {configure :configure found :filters}
        (if code-file
          (try (named-filters/load-code-file (str (fs/normalize (fs/absolutize code-file))))
               (catch e (u/fail code-file ": " (u/message e))))
          {:filters {}})
        holder (if configure code-file (or data-file code-file))]
    (if (nil? holder)
      (prepare-settings {} reserved nil)
      (let [loaded (try (prepare-settings (if configure (configure data) data) reserved found)
                        (catch e (u/fail holder ": " (u/message e))))]
        (assoc-in loaded [:settings :file-name] (fs/file-name holder))))))
