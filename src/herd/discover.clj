; Finding the git and jj repositories that lie below a directory.
(ns herd.discover
  (:require [herd.util :as u]
            [herd.vcs :as vcs]))

(defn repository?
  "Whether `directory` is the root of a git or jj repository."
  [directory]
  (some? (vcs/detect directory)))

(defn- child-directories
  "The sorted child directories. Skip directories that cannot be read."
  [directory hidden? follow-links?]
  (let [names (try (os/list-dir directory) (catch e []))
        markers (vcs/marker-names)]
    (sort (keep (fn [name]
                  (when (and (not (markers name))
                             (or hidden? (not (u/starts? name "."))))
                    (let [child (u/join directory name)
                          mode (u/lstat-type child)]
                      (when (or (= :directory mode)
                                ; stat rejects broken links and targets that
                                ; are not directories.
                                (and follow-links?
                                     (= :link mode)
                                     (= :directory (u/stat-type child))))
                        child))))
                names))))

(defn find-repositories
  "Find git and jj repositories at or below `root`, outermost first, as
  {:path :vcs}. Stop at repositories. :hidden? includes dot directories,
  :follow-links? follows symbolic links, and :max-depth limits the walk."
  [root {:keys [max-depth hidden? follow-links?]}]
  (let [start (u/abspath root)]
    (when-not (= :directory (u/stat-type start))
      (u/fail root " is not a directory"))
    (loop [stack [[start 0]]
           visited #{}
           found []]
      (if (empty? stack)
        found
        (let [[directory depth] (peek stack)
              stack (pop stack)
              resolved (when follow-links? (try (os/realpath directory) (catch e directory)))]
          (if (and follow-links? (visited resolved))
            (recur stack visited found)
            (let [visited (if follow-links? (conj visited resolved) visited)
                  vcs-id (vcs/detect directory)
                  found (if vcs-id (conj found {:path directory :vcs vcs-id}) found)
                  children (if (and (nil? vcs-id) (or (nil? max-depth) (< depth max-depth)))
                             (child-directories directory hidden? follow-links?)
                             [])]
              ; Push the children in reverse to keep sorted depth-first order.
              (recur (into stack (map (fn [child] [child (inc depth)])) (reverse children))
                     visited
                     found))))))))
