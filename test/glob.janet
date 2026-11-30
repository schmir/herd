# Tests for glob matching.
(use spork/test)
(import ../src/glob)

(start-suite "glob")

(defn- matches
  "Assert that the glob `pattern` matches `text`."
  [pattern text]
  (assert (glob/match? pattern text) (string pattern " should match " text)))

(defn- misses
  "Assert that the glob `pattern` does not match `text`."
  [pattern text]
  (assert (not (glob/match? pattern text)) (string pattern " should not match " text)))

(matches "abc" "abc")
(misses "abc" "abcd")
(misses "abc" "ab")
(matches "" "")
(misses "" "a")

(matches "*" "")
(matches "*" "anything")
(misses "*" "not/this")
(matches "team/*" "team/api")
(misses "team/*" "team/a/b")
(misses "team/*" "other/api")
(matches "*-api" "team-api")
(misses "*-api" "team-api-old")
(misses "*-api" "a/team-api")
(matches "a*b*c" "a1b2c")
(matches "a*b*c" "abbbc")
(misses "a*b*c" "a1b2")
(matches "*a*" "bab")
(matches "**" "x")
(matches "**" "")
(matches "**" "a/b/c")

# A star must go back, because the first b is not the one to end on.
(matches "*b" "abb")
(matches "a*bc" "abbc")

(matches "a?c" "abc")
(misses "a?c" "ac")
(misses "a?c" "abbc")
(misses "a?c" "a/c")

# A double star crosses "/".
(matches "team/**" "team/a/b")
(matches "team/**" "team/")
(misses "team/**" "team")
(matches "**team**" "x/team/y")
(matches "a**b" "a/x/b")
(misses "a*b" "a/b")
(matches "a**b" "ab")

# A double star and a slash also match no component at all.
(matches "**/x" "x")
(matches "**/x" "a/x")
(matches "**/x" "a/b/x")
(misses "**/x" "a/b/y")
(misses "**/x" "ax")
(matches "**/*-api" "foo-api")
(matches "**/*-api" "team/foo-api")
(matches "**/*-api" "a/b/foo-api")
(misses "**/*-api" "a/b/foo-api/c")
(matches "a/**/b" "a/b")
(matches "a/**/b" "a/x/b")
(matches "a/**/b" "a/x/y/b")
(misses "a/**/b" "ab")
(matches "**/**/x" "x")
(matches "**/**/x" "a/b/x")
(matches "***" "a/b")
(matches "***/x" "a/x")

(matches "a\\*b" "a*b")
(misses "a\\*b" "axb")
(matches "a\\\\b" "a\\b")

(end-suite)
