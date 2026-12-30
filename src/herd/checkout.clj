; The checkout a repository is given: what chooses one, and what is on disk.
(ns herd.checkout
  (:require [babashka.fs :as fs]
            [clojure.string :as string]
            [herd.util :as u]
            [herd.vcs :as vcs]))

(def url-keys
  "The names a repository list may give the URL a repository is cloned from."
  ["clone_url" "ssh_url"])

(defn url-key
  "The key that holds the clone URL of the list entry `entry`. clone_url wins
  when it is set and not empty, and ssh_url is used only when it is not. A
  JSON null is not set. With neither set it is clone_url, the key an error
  names."
  [entry]
  (let [preferred (get entry "clone_url")]
    (cond
      (and (some? preferred) (not= "" preferred))
        "clone_url"
      (some? (get entry "ssh_url"))
        "ssh_url"
      :else
        "clone_url")))

(def default-repository-options
  "Default repository options. Their keys are the options that each
  configuration level accepts."
  {:vcs (vcs/vcs-name vcs/default-id)})

(def option-keys
  "Repository option names accepted at each configuration level."
  [:vcs])

(defn validate-repository-options
  "Validate repository options and return `options`. Use `where` and the
  spelling of the format in errors."
  ([options where] (validate-repository-options options where ":vcs"))
  ([options where spelling]
   (when (contains? options :vcs)
     (when-not (vcs/known? (get options :vcs))
       (u/fail where
               " has an invalid " spelling
               "; expected "
               (string/join " or " (map u/describe (vcs/names))))))
   options))

(defn- vacant?
  "Whether nothing, or an empty directory, is at `path`."
  [path]
  (cond
    ; lstat, since stat reads a dangling link as nothing at all, though the
    ; link itself is in the way.
    (not (u/present? path))
      true
    ; A directory that cannot be read may hold anything, so clone must not
    ; fill it.
    (fs/directory? path)
      (empty? (try (os/list-dir path) (catch e [nil])))
    :else
      false))

(defn checkout-status
  "Say what is on disk at the path of a repository: :ok for a git or jj
  repository, :missing for nothing or an empty directory, and :blocked for
  anything else."
  [repository]
  (cond
    (vcs/detect (:path repository))
      :ok
    (vacant? (:path repository))
      :missing
    :else
      :blocked))
