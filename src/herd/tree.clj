; A tree view of the filesystem that the configuration describes: the
; directories its repository lists are placed at, marked with the lists, and
; the repositories checked out beneath them.
(ns herd.tree
  (:require [babashka.fs :as fs]
            [clojure.string :as string]
            [herd.config :as config]
            [herd.named-filters :as named-filters]
            [herd.util :as u]))

(defn- path-parts [path]
  (cond
    (empty? path)
      []
    ; A repository right below its anchor, as most are.
    (not (u/includes? path "/"))
      [path]
    :else
      (filterv (fn [part] (not (empty? part))) (string/split path "/"))))

; A node of the filesystem trie is a map with :children, by name,
; :placements, each {:source :broken? :trie}, :repository? where a
; repository is checked out, and :status. A missing key has its default.

(defn- children [node] (get node :children {}))
(defn- placements [node] (get node :placements []))

(defn- update-node
  "`trie` with `f` applied to the node at `parts`, made on the way."
  [trie parts f]
  (if (empty? parts)
    (f trie)
    (let [kids (children trie)
          part (first parts)]
      (assoc trie :children (assoc kids part (update-node (get kids part {}) (rest parts) f))))))

(defn- describe-source
  "Name the list of a placement and the options it sets, and why it is broken."
  [placement list-label broken]
  (let [strip (:strip-components placement)
        notes (cond-> []
                (:vcs placement) (conj (str "vcs " (:vcs placement)))
                (seq (:use-filters placement))
                (conj (str "filters "
                           (string/join ", "
                                        (map named-filters/step-label (:use-filters placement)))))
                broken (conj (str "broken: " broken))
                (if (string? strip) true (pos? strip))
                (conj (str "strip " (if (string? strip) (u/describe strip) strip))))]
    (str list-label (if (empty? notes) "" (str " [" (string/join "; " notes) "]")))))

(defn- ignored-list-entries
  "One display node for each list that the settings leave out."
  [settings list-paths]
  (into []
        (keep (fn [list-path]
                (let [list-name (fs/file-name list-path)]
                  (when (config/list-ignored? settings list-name)
                    {:label list-name
                     :note " (ignored: no :checkouts row places it)"
                     :ignored? true
                     :children []}))))
        list-paths))

(def- broken-notes
  {:no-list-file "list file missing"})

(defn- filesystem-trie
  "Arrange the anchors of `placement-records` into a trie, and the
  repositories of each into a trie of its own at its anchor. A repository
  outside its anchor goes into the filesystem trie itself."
  [placement-records]
  (reduce
   (fn [trie {placement :placement list-label :label repositories :repositories problem :broken}]
     (let [broken (when problem (get broken-notes (:kind problem)))
           anchor (:path placement)
           anchor-parts (path-parts anchor)
           ; Most repositories lie beneath their anchor, so only the part
           ; after it is split: the whole path is long.
           prefix (if (u/ends? anchor "/") anchor (str anchor "/"))
           mark (fn [node] (assoc node :repository? true))
           [own trie] (reduce
                       (fn [[own trie] repository]
                         (let [path (:path repository)]
                           (cond
                             ; Nothing after the prefix is the anchor itself.
                             (u/starts? path prefix)
                               [(update-node own (path-parts (subs path (count prefix))) mark)
                                trie]
                             (= (path-parts path) anchor-parts)
                               [(mark own) trie]
                             :else
                               [own (update-node trie (path-parts path) mark)])))
                       [{} trie]
                       repositories)]
       (update-node trie
                    anchor-parts
                    (fn [node]
                      (assoc node
                             :placements
                             (conj (placements node)
                                   {:source (describe-source placement list-label broken)
                                    :broken? (boolean broken)
                                    :trie own}))))))
   {}
   placement-records))

(defn- annotation [& parts]
  (let [present (filter some? parts)]
    (if (empty? present) "" (str " (" (string/join ", " present) ")"))))

(defn- sorted-names [node] (sort (keys (children node))))

(declare display-directory)

(defn- leaf?
  "Whether `node` is a repository with nothing below it and no placement."
  [node]
  (and (:repository? node) (empty? (placements node)) (empty? (children node))))

(defn- display
  "The display nodes for the trie node `node` named `node-name`, with the
  directories that hold nothing but one more directory folded into its name.
  A directory that placements are anchored at ends the fold, and is shown
  once for each placement, with the repositories of that placement."
  [node-name node list?]
  (if (leaf? node)
    ; A repository with nothing below it, as most are: its line alone.
    [{:label node-name
      :note (annotation nil (:status node) nil)
      :repository? true
      :broken? nil
      :children []}]
    (display-directory node-name node list?)))

(defn- display-directory
  "The display nodes for the trie node `node` named `node-name`, as display
  gives them, for a node that is not a lone repository."
  [node-name node list?]
  (let [[node-label end]
        (loop [node-label node-name
               end node]
          (let [kids (children end)]
            (if (and (empty? (placements end))
                     (not (:repository? end))
                     (= 1 (count kids))
                     (let [only (first (vals kids))]
                       (or (seq (children only)) (not (:repository? only)))))
              (let [[only-name only] (first kids)]
                (recur (str node-label "/" only-name) only))
              [node-label end])))
        anchored (placements end)
        entries (cond
                  (empty? anchored)
                    [{:note nil :tries [end]}]
                  (= 1 (count anchored))
                    (let [p (first anchored)]
                      [{:note (:source p)
                        :broken? (:broken? p)
                        :tries [(:trie p) end]
                        :anchor? (:repository? (:trie p))}])
                  :else
                    (concat (map (fn [p]
                                   {:note (:source p)
                                    :broken? (:broken? p)
                                    :tries [(:trie p)]
                                    :anchor? (:repository? (:trie p))})
                                 anchored)
                            (if (empty? (children end)) [] [{:note nil :tries [end]}])))]
    (mapv (fn [{note :note broken? :broken? tries :tries anchor? :anchor?}]
            (let [listed (mapcat (fn [[index trie]]
                                   (map (fn [[n child]] [n index child]) (children trie)))
                          (map-indexed vector tries))
                  ; Without list?, a lone repository is only counted, so
                  ; it is not drawn or sorted.
                  skipped (if list? 0 (count (filter (fn [[_ _ child]] (leaf? child)) listed)))
                  drawn (if list? listed (remove (fn [[_ _ child]] (leaf? child)) listed))
                  ; By name, then by trie.
                  below (if (= 1 (count tries))
                          (sort-by first drawn)
                          (sort-by (fn [[n index _]] [n index]) drawn))
                  directory? (or (pos? (count anchored))
                                 (seq listed)
                                 (not (:repository? end)))
                  shown (vec (concat (if anchor? [{:label "." :repository? true :children []}] [])
                                     (mapcat (fn [[n _ child]] (display n child list?)) below)))
                  others (into [] (remove :repository?) shown)
                  counted (+ skipped (count (filter :repository? shown)))
                  kids (if list? shown others)
                  count-note (when (pos? counted)
                               (if (= 1 counted) "1 repository" (str counted " repositories")))]
              {:label (str node-label (if directory? "/" ""))
               :note (annotation note (:status end) count-note)
               :repository?
               (and (:repository? end) (empty? anchored) (empty? kids) (zero? counted))
               :broken? broken?
               :children kids}))
          entries)))

(defn- roots-of
  "The display nodes of the filesystem `trie`, from the directory where its
  paths part, with the repositories listed only if `list?`. Where no anchor
  holds the paths together, each branch is a root of its own with `split?`."
  [trie list? split?]
  (let [[root parts] (loop [root trie
                            parts []]
                       (if (and (empty? (placements root))
                                (not (:repository? root))
                                (= 1 (count (children root))))
                         (let [[n child] (first (children root))]
                           (recur child (conj parts n)))
                         [root parts]))
        start (str "/" (string/join "/" parts))
        shown (if (and split? (empty? (placements root)) (not (:repository? root)))
                ; No anchor holds the others, so name the way down in each root.
                (mapcat (fn [n]
                          (display (str (if (= "/" start) "" start) "/" n)
                                   (get (children root) n)
                                   list?))
                 (sorted-names root))
                (display start root list?))]
    ; A root is a path to copy, so it has no closing slash, unless it is all of it.
    (mapv (fn [r]
            (let [l (:label r)]
              (if (and (> (count l) 1) (u/ends? l "/"))
                (assoc r :label (subs l 0 (dec (count l))))
                r)))
          shown)))

(defn build
  "The display nodes of the configuration in `directory` as `config` loaded
  it. Raises on a configuration that cannot be read. Every directory gives
  the number of repositories directly in it, and lists them only with
  `list?`."
  [directory config list?]
  (let [settings (:settings config)
        ; The catalog merges the lists, so the tree refuses what a selection refuses.
        catalog (config/load-repository-catalog directory settings)]
    (vec (concat (roots-of (filesystem-trie (:placements catalog)) list? true)
                 (ignored-list-entries settings (:repository-lists catalog))))))

(defn from-paths
  "The display nodes of the repositories at `entries`, each {:path :status},
  with every repository listed."
  [entries]
  (if (empty? entries)
    []
    (roots-of (reduce (fn [trie {path :path status :status}]
                        (update-node trie
                                     (path-parts path)
                                     (fn [node]
                                       (cond-> (assoc node :repository? true)
                                         status (assoc :status status)))))
                      {}
                      entries)
              true
              false)))

(def- repository-color "\u001b[32m")
(def- broken-color "\u001b[31m")
(def- note-color "\u001b[2m")

(defn render
  "The lines that draw the display `nodes`, with box-drawing branches and a
  blank line between roots. With `color?`, the repositories are in color,
  the notes dimmed, and a broken placement or an ignored list in red."
  [nodes color?]
  (let [paint (fn [node]
                (let [node-label (:label node)
                      note (or (:note node) "")]
                  (if (and color? (or (:broken? node) (:ignored? node)))
                    (str broken-color node-label note "\u001b[0m")
                    (str (if (and color? (:repository? node))
                           (str repository-color node-label "\u001b[0m")
                           node-label)
                         (if (and color? (not (empty? note)))
                           (str note-color note "\u001b[0m")
                           note)))))
        walk (fn walk [kids prefix]
               (mapcat (fn [[index child]]
                         (let [last? (= index (dec (count kids)))]
                           (cons (str prefix (if last? "└── " "├── ") (paint child))
                                 (walk (:children child) (str prefix (if last? "    " "│   "))))))
                (map-indexed vector kids)))]
    (into []
          (comp (map-indexed (fn [index node]
                               (concat (if (zero? index) [] [""])
                                       [(paint node)]
                                       (walk (:children node) ""))))
                cat)
          nodes)))
