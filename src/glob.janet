# Simple glob matching, for the filters that take a pattern.

(defn- tokens
  ``The tokens of the glob `pattern`: :star, :globstar, :deep, :any, or the
  string of the byte to match. A run of two or more stars is :deep when a
  slash follows it, and :globstar otherwise. A backslash makes the next byte
  a plain one.``
  [pattern]
  (def out @[])
  (var index 0)
  (while (< index (length pattern))
    (def byte (pattern index))
    (cond
      (= byte (chr "*"))
      (do
        (def start index)
        (while (= (get pattern (+ index 1)) (chr "*")) (++ index))
        (cond
          (= start index) (array/push out :star)
          (= (get pattern (+ index 1)) (chr "/")) (do (++ index) (array/push out :deep))
          (array/push out :globstar)))
      (= byte (chr "?")) (array/push out :any)
      (and (= byte (chr "\\")) (< (+ index 1) (length pattern)))
      (do (++ index) (array/push out (string/from-bytes (pattern index))))
      (array/push out (string/from-bytes byte)))
    (++ index))
  out)

(defn- rule-name
  "The name of the grammar rule for the token at `index`."
  [index]
  (keyword "r" index))

(defn- grammar
  ``The PEG grammar for the glob `pattern`. Each token has a rule that names
  the rule for the rest of the pattern, so the grammar is as long as the
  pattern. A PEG does not backtrack into a repeat. A star therefore skips
  bytes until the rest of the pattern matches up to the end of the text. The
  first such place is the one a backtracking matcher finds.``
  [pattern]
  (def wanted (tokens pattern))
  (def rules @{:main (rule-name 0)})
  (put rules (rule-name (length wanted)) -1)
  (eachp [index token] wanted
    (def next (rule-name (+ index 1)))
    (put rules (rule-name index)
         (case token
           :star ~(* (any (* (not ,next) (not "/") 1)) ,next)
           :globstar ~(* (any (if-not ,next 1)) ,next)
           :deep ~(+ ,next (* (any (* (not (* "/" ,next)) 1)) "/" ,next))
           :any ~(* (not "/") 1 ,next)
           ~(* ,token ,next))))
  (table/to-struct rules))

(def- compiled
  "The compiled glob patterns, by pattern, since a filter uses one for every entry."
  @{})

(defn match?
  ``Whether the whole of `text` matches the glob `pattern`. `*` matches any
  run of bytes but "/", also an empty one. `?` matches one byte but "/".
  `**` matches any run of bytes, "/" too. `**/` matches the same, and also
  nothing, so `**/x` matches `x`, `a/x` and `a/b/x`. A backslash makes the
  next byte match as itself. Other bytes match as themselves.``
  [pattern text]
  (unless (has-key? compiled pattern)
    (put compiled pattern (peg/compile (grammar pattern))))
  (truthy? (peg/match (compiled pattern) text)))
