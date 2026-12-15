; Helpers that the other namespaces share: errors, text and paths.
(ns herd.util)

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

; Paths, as spork/path has them for POSIX.

(def sep "/")

(defn abspath? [path] (starts? path "/"))

(declare normalize-parts)

(defn normalize
  "Remove . and .. and empty parts from `path`. A trailing slash stays. An
  empty result is a dot."
  [path]
  (if (and (not (empty? path))
           (not (starts? path "."))
           (not (includes? path "//"))
           (not (includes? path "/."))
           (or (= "/" path) (not (ends? path "/"))))
    ; Most paths are normal already, and the full work is slow.
    path
    (normalize-parts path)))

(defn- normalize-parts
  "Normalize `path` part by part."
  [path]
  (let [lead (if (starts? path "/") "/" "")
        parts (string/split path "/")
        trailing? (and (ends? path "/") (some (fn [p] (not (empty? p))) parts))
        spans (filter (fn [p] (not (empty? p))) parts)
        result (loop [accum []
                      seen 0
                      items spans]
                 (if (empty? items)
                   accum
                   (let [x (first items)]
                     (cond
                       (= "." x)
                         (recur accum seen (rest items))
                       (= ".." x)
                         (if (and (= "" lead) (zero? seen))
                           (recur (conj accum x) seen (rest items))
                           (recur (if (empty? accum) accum (pop accum))
                                  (if (pos? seen) (dec seen) seen)
                                  (rest items)))
                       :else
                         (recur (conj accum x) (inc seen) (rest items))))))
        joined (string/join "/" (if trailing? (conj result "") result))
        ret (str lead joined)]
    (if (= "" ret) "." ret)))

(defn join
  "Join path elements and normalize the result."
  [& elements]
  (normalize (string/join "/" elements)))

(defn abspath
  "The absolute form of `path`, relative to `cwd`, the working directory unless given."
  ([path] (abspath path nil))
  ([path cwd]
   (if (abspath? path)
     (normalize path)
     (join (or cwd (os/cwd)) path))))

(defn- last-sep
  "The index after the last slash of `path`, or nil."
  [path]
  (let [i (string/last-index-of path "/")]
    (when i (inc i))))

(defn basename [path]
  (let [p (last-sep path)]
    (if p (subs path p) path)))

(defn dirname
  "The directory part of `path`, with its trailing slash."
  [path]
  (let [p (last-sep path)]
    (cond
      (nil? p)
        path
      :else
        (subs path 0 p))))

(defn parent [path]
  (let [p (last-sep path)]
    (cond
      (nil? p)
        path
      (= p 1)
        "/"
      :else
        (subs path 0 (dec p)))))

(defn parts [path] (string/split path "/" -1))

(defn relpath
  "The path that leads from `source` to `target`."
  [source target]
  (let [source-parts (filter (fn [p] (not (empty? p))) (parts (abspath source)))
        target-parts (filter (fn [p] (not (empty? p))) (parts (abspath target)))
        same (loop [n 0
                    a source-parts
                    b target-parts]
               (if (and (seq a) (seq b) (= (first a) (first b)))
                 (recur (inc n) (rest a) (rest b))
                 n))]
    (normalize (string/join "/"
                            (concat (repeat (- (count source-parts) same) "..")
                                    (drop same target-parts))))))

(defn stat-type
  "The :type of what is at `path`, following links, or nil."
  [path]
  (try (:type (os/stat path)) (catch e nil)))

(defn lstat-type
  "The :type of what is at `path`, not following links, or nil."
  [path]
  (try (:type (os/lstat path)) (catch e nil)))
