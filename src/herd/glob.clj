; Simple glob matching, for the filters that take a pattern. A glob becomes
; a regular expression.
(ns herd.glob
  (:require [clojure.string :as string]))

(defn- tokens
  "The tokens of the glob `pattern`: :star, :globstar, :deep, :any, or the
  character to match. A run of two or more stars is :deep when a slash
  follows it, and :globstar otherwise. A backslash makes the next character
  a plain one."
  [pattern]
  (let [chars (vec pattern)
        n (count chars)]
    (loop [i 0
           out []]
      (if (>= i n)
        out
        (let [c (chars i)]
          (cond
            (= c "*")
              (let [end (loop [j i] (if (= (get chars (inc j)) "*") (recur (inc j)) j))]
                (cond
                  (= end i)
                    (recur (inc i) (conj out :star))
                  (= (get chars (inc end)) "/")
                    (recur (+ end 2) (conj out :deep))
                  :else
                    (recur (inc end) (conj out :globstar))))
            (= c "?")
              (recur (inc i) (conj out :any))
            (and (= c "\\") (< (inc i) n))
              (recur (+ i 2) (conj out (chars (inc i))))
            :else
              (recur (inc i) (conj out c))))))))

(defn- quote-char
  "The regular expression text that matches the character `c` only."
  [c]
  (if (string/includes? "\\.+*?()|[]{}^$" c) (str "\\" c) c))

(defn- token-regex
  "The regular expression text for one token of a glob."
  [token]
  (case token
    :star "[^/]*"
    :globstar ".*"
    :deep "(?:.*/)?"
    :any "[^/]"
    (quote-char token)))

(def- compiled
  "The regular expression of a glob pattern, cached by pattern, since a
  filter uses one for every entry. The (?s) flag lets a dot match a newline."
  (memoize
   (fn [pattern]
     (re-pattern (str "(?s)" (string/join (map token-regex (tokens pattern))))))))

(defn match?
  "Whether the whole of `text` matches the glob `pattern`. * matches any run
  of characters but /, also an empty one. ? matches one character but /. **
  matches any run of characters, / too. **/ matches the same, and also
  nothing. A backslash makes the next character match as itself."
  [pattern text]
  (boolean (re-matches (compiled pattern) text)))
