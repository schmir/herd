; Comparing the configured repositories with the ones on disk.
(ns herd.survey
  (:require [babashka.fs :as fs]
            [herd.discover :as discover]
            [herd.location :as location]
            [herd.util :as u]
            [herd.vcs :as vcs]))

(defn discover-root
  "The directory that a discovery from `at-path` starts at: the innermost
  repository that contains `at-path`, or `at-path` itself."
  [at-path]
  (loop [directory (str (fs/normalize (fs/absolutize at-path)))]
    (let [parent (some-> (fs/parent directory)
                         str)]
      (cond
        (discover/repository? directory)
          directory
        (nil? parent)
          (str (fs/normalize (fs/absolutize at-path)))
        :else
          (recur parent)))))

(defn extra-repositories
  "The repositories in `discovered` that no repository in `configured`
  names, comparing paths the way selection does."
  [discovered configured]
  (let [known (into #{} (map (comp location/resolved-path :path)) configured)]
    (into [] (remove (comp known location/resolved-path :path)) discovered)))

(defn remote-url
  "The URL of the origin remote of a discovered repository, or nil."
  [repository]
  (vcs/remote-url (:vcs repository) (:path repository)))
