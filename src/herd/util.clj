; Helpers that the other namespaces share: errors and text.
(ns herd.util
  (:require [babashka.fs :as fs]
            [clojure.string :as string]))

(defn fail
  "Raise an error with the text `message`."
  [& parts]
  (throw (ex-info (apply str parts) {})))

(defn message
  "The text of the error `e`: the message of an ex-info, or of a run-time
  error with its path, or the value itself."
  [e]
  (cond
    (string? e)
      e
    (map? e)
      (let [m (or (:message e) (str e))
            p (:path e)]
        (if (and p (= :runtime-error (:type e)))
          (str p
               ": "
               (case (:error e)
                 :FileNotFound
                   "No such file or directory"
                 :AccessDenied
                   "Permission denied"
                 :NotDir
                   "Not a directory"
                 :IsDir
                   "Is a directory"
                 :FileExists
                   "File exists"
                 m))
          m))
    :else
      (str e)))

(defn describe
  "The value `x` as Janet's describe writes it: a string in quotes."
  [x]
  (pr-str x))

(defn starts? [s prefix] (string/starts-with? s prefix))
(defn ends? [s suffix] (string/ends-with? s suffix))

(defn includes? [s part] (string/includes? s part))

(defn- char-class
  "The regular expression text for a class of the characters in `chars`."
  [chars]
  (str "["
       (string/join (map (fn [c] (if (re-matches #"[A-Za-z0-9]" c) c (str "\\" c))) chars))
       "]"))

(defn trim-chars
  "Remove the characters in `chars` from both ends of `s`."
  [s chars]
  (let [class (char-class chars)]
    (string/replace s (re-pattern (str "^" class "+|" class "+$")) "")))

(defn triml-chars
  "Remove the characters in `chars` from the start of `s`."
  [s chars]
  (string/replace-first s (re-pattern (str "^" (char-class chars) "+")) ""))

(defn trimr-chars
  "Remove the characters in `chars` from the end of `s`."
  [s chars]
  (string/replace-first s (re-pattern (str (char-class chars) "+$")) ""))

(defn repeat-str [s n] (string/join (repeat (max 0 n) s)))

(defn errln
  "Print the parts and a newline to stderr."
  [& parts]
  (eprintln (apply str parts)))

(defn present?
  "Whether anything is at `path`, without following a link. A path that
  cannot be read counts as absent."
  [path]
  (try (fs/exists? path {:nofollow-links true}) (catch e false)))
