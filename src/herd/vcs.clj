; The version control systems herd works with: how to tell which one a
; repository uses, and what to ask each of them.
(ns herd.vcs
  (:require [babashka.fs :as fs]
            [clojure.string :as string]
            [herd.process :as process]
            [herd.util :as u]))

; In the order that decides when a directory holds more than one: jj controls
; a colocated repository, so it comes first.
(def- ids [:jj :git])

(def default-id
  "The VCS of the repositories that do not select one."
  :git)

(defn- unsupported [id]
  (u/fail "unsupported VCS " (u/describe id)))

(defn vcs-name
  "The name users write for the VCS `id`."
  [id]
  (case id
    :git "git"
    :jj "jj"
    (unsupported id)))

(defn- marker [id]
  (case id
    :git ".git"
    :jj ".jj"
    (unsupported id)))

(def- sorted-names (sort (map vcs-name ids)))

(defn names
  "The names users write for a VCS, sorted."
  []
  sorted-names)

(def- known-names (set sorted-names))

(defn known?
  "Whether `text` is the name a user may write for a VCS."
  [text]
  (boolean (known-names text)))

(def- by-name (into {} (map (fn [id] [(vcs-name id) id])) ids))

(defn parse
  "The VCS that the text of a user names. Raise when it names none."
  [text]
  (or (get by-name text)
      (u/fail "unknown VCS " (u/describe text))))

(def- markers (into #{} (map marker) ids))

(defn marker-names
  "The set of marker names, which a walk must not enter."
  []
  markers)

(defn detect
  "The VCS whose marker is in `directory`, or nil. A .git marker can be a
  file or a directory."
  [directory]
  (first (filter (fn [id] (u/present? (fs/path directory (marker id)))) ids)))

(defn command-key
  "The key of a custom command that holds its command for the VCS `id`."
  [id]
  (case id
    :git :command-git
    :jj :command-jj
    (unsupported id)))

(defn filter-key
  "The key of a shell filter that holds its command for the VCS `id`."
  [id]
  (case id
    :git :sh-git
    :jj :sh-jj
    (unsupported id)))

(defn state-command [id path]
  (case id
    :git ["git" "-C" path "status" "--porcelain"]
    ; jj is not told to leave the working copy alone, since it would then
    ; miss edits it did not snapshot yet.
    :jj ["jj" "-R" path "log" "-r" "@" "--no-graph" "-T" "empty"]
    (unsupported id)))

(defn parse-state
  "Say :dirty or :clean from the output of the state command."
  [id output]
  (let [text (string/trim output)]
    (case id
      :git (if (empty? text) :clean :dirty)
      ; The working-copy commit is empty exactly when there is nothing to
      ; commit.
      :jj (case text
            "true" :clean
            "false" :dirty
            (u/fail "unexpected output from jj: " (u/describe text)))
      (unsupported id))))

(defn remote-command [id path]
  (case id
    :git ["git" "-C" path "remote" "get-url" "origin"]
    ; Asking about a remote must not snapshot the working copy.
    :jj ["jj" "--ignore-working-copy" "-R" path "git" "remote" "list"]
    (unsupported id)))

(defn- origin-from-jj [output]
  (some (fn [line]
          (let [[remote url] (string/split (string/trim line) " " 2)]
            (when (and (= "origin" remote) url) (string/trim url))))
        (string/split output "\n")))

(defn parse-remote
  "The URL of the origin in the output of the remote command, or nil."
  [id output]
  (case id
    :git (not-empty (string/trim output))
    :jj (origin-from-jj output)
    (unsupported id)))

(defn clone-command
  "The command that clones `url` to `path` with the VCS program `executable`."
  [id executable url path]
  (case id
    :git [executable "clone" "--" url path]
    :jj [executable "git" "clone" "--colocate" "--" url path]
    (unsupported id)))

(defn state
  "Say whether the working copy at `path` has changes: :dirty or :clean.
  Raise when the VCS cannot say."
  [id path]
  (let [[program & args] (state-command id path)
        executable (fs/which program)]
    (when-not executable
      (u/fail "cannot find " program " to read the state"))
    (let [result (process/capture (vec (cons executable args)))]
      (when-not (zero? (:status result))
        (u/fail program " failed: " (string/trim (:err result))))
      (parse-state id (:out result)))))

(defn remote-url
  "The URL of the origin of the repository at `path`, or nil."
  [id path]
  (let [[program & args] (remote-command id path)]
    (when-let [executable (fs/which program)]
      (let [result (process/capture (vec (cons executable args)))]
        (when (zero? (:status result))
          (not-empty (parse-remote id (:out result))))))))
