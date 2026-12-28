; Choosing configured repositories by filesystem location.
(ns herd.location
  (:require [babashka.fs :as fs]
            [herd.util :as u]))

(defn- trim-slashes
  "Drop trailing slashes, which normalisation keeps but comparison must not."
  [path]
  (let [trimmed (u/trimr-chars path "/")]
    (if (empty? trimmed) "/" trimmed)))

(defn resolved-path
  "The absolute `path` with the symlinks resolved in as much of it as exists.
  A repository that is not checked out yet keeps the part that does not
  exist."
  [path]
  (loop [head (str (fs/normalize (fs/absolutize path)))
         missing ()]
    (if (and (not= "/" head) (not (u/present? head)))
      (recur (str (fs/parent head)) (cons (fs/file-name head) missing))
      (let [resolved (trim-slashes (try (os/realpath head) (catch e head)))]
        (if (empty? missing)
          resolved
          (str (fs/normalize (apply fs/path resolved missing))))))))

(defn- caching-resolved-path
  "A function that gives the resolved-path of a path, and asks the
  filesystem once for each distinct path."
  []
  (memoize resolved-path))

(defn contains-path?
  "Whether `ancestor` equals `descendant` or contains it. Compares whole
  segments, so /srv/foobar is not contained by /srv/foo."
  [ancestor descendant]
  (or (= ancestor descendant)
      (u/starts? descendant (if (= "/" ancestor) ancestor (str ancestor "/")))))

(defn configured-anchors
  "The resolved form of every anchor that the `repositories` are configured
  under, each once, in the order first seen."
  [repositories]
  (let [resolve-anchor (caching-resolved-path)]
    (into [] (comp (mapcat :anchors) (map resolve-anchor) (distinct)) repositories)))

(defn containing-anchors
  "Each configured anchor that contains `at-path`."
  [at-path repositories]
  (let [resolved-at-path (resolved-path at-path)]
    (filter (fn [anchor] (contains-path? anchor resolved-at-path))
            (configured-anchors repositories))))

(defn broken-at
  "The broken placements, each {:anchor :message}, that a selection at
  `at-path` has to read. With `all-anchors?` a placement matters as well
  when `at-path` contains its anchor."
  [at-path broken all-anchors?]
  (let [resolved-at-path (resolved-path at-path)]
    (filter (fn [placement]
              (let [anchor (resolved-path (:anchor placement))]
                (or (contains-path? anchor resolved-at-path)
                    (and all-anchors? (contains-path? resolved-at-path anchor)))))
            broken)))

(defn locate-repositories-under-anchors
  "Keep the repositories configured under one of the `selected-anchors` that
  are at `at-path`, beneath it or contain it."
  [at-path repositories selected-anchors]
  (let [resolved-at-path (resolved-path at-path)
        resolve-anchor (caching-resolved-path)
        selected-anchors (set selected-anchors)]
    (filterv (fn [repository]
               (let [candidate (resolved-path (:path repository))]
                 (and (some (comp selected-anchors resolve-anchor)
                            (get repository :anchors []))
                      (or (contains-path? resolved-at-path candidate)
                          (contains-path? candidate resolved-at-path)))))
             repositories)))
