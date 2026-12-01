# Tests for the list filters that herd has built in.
(use spork/test)
(import ../src/builtin-filters)

(start-suite "builtin-filters")

(defn- keeps?
  "Whether the built-in list filter `name` keeps `entry`, given `arguments`."
  [name entry & arguments]
  ((get-in builtin-filters/registry [name :value]) entry ;arguments))

(def api {"path" "team/api" "clone_url" "https://example.test/acme/api.git"
          "ssh_url" "git@example.test:acme/api.git" "group" "platform" "tier" 1
          "archived" false})
(def tool {"path" "tools/x" "vcs" "jj"})

(assert (keeps? "vcs" api "git") "vcs defaults to git")
(assert (not (keeps? "vcs" api "jj")))
(assert (keeps? "vcs" tool "jj"))
(with-dyns [:herd-default-vcs "jj"]
  (assert (keeps? "vcs" {"path" "x"} "jj") "the default of the row applies")
  (assert (not (keeps? "vcs" {"path" "x"} "git")))
  (assert (keeps? "vcs" {"path" "x" "vcs" "git"} "git") "the entry has priority"))

(assert (keeps? "path" api "team/*"))
(assert (keeps? "path" api "**/api"))
(assert (keeps? "path" {"path" "api"} "**/api") "no directory is also a match")
(assert (not (keeps? "path" {"path" "team/sub/api"} "team/*")))
(assert (keeps? "path" {"path" "team/sub/api"} "team/**"))
(assert (not (keeps? "path" tool "team/*")))

(assert (keeps? "url" api "**example.test/acme/*") "the clone URL is checked")
(assert (keeps? "url" api "git@**") "the SSH URL is checked")
(assert (not (keeps? "url" api "git@*")) "a star stops at a slash")
(assert (not (keeps? "url" api "**gitlab**")))
(assert (not (keeps? "url" tool "**")) "an entry without a URL has none to match")

# The URLs fall at about 0.4 (beta), 8.2 (delta) and 68.6 (zeta) percent.
(def beta {"path" "b" "clone_url" "https://example.com/beta.git"})
(def zeta {"path" "z" "ssh_url" "https://example.com/zeta.git"})
(assert (keeps? "sample" beta "10") "the first PERCENT percent")
(assert (not (keeps? "sample" zeta "10")))
(assert (keeps? "sample" zeta "60:") "a range from LOW")
(assert (keeps? "sample" beta "0:9"))
(assert (not (keeps? "sample" beta "9:20")) "a range is half open")
(assert (keeps? "sample" zeta "60:") "the SSH URL counts when there is no other")
(assert (not (keeps? "sample" {"path" "x"} "100")) "an entry without a URL is not picked")
(assert (try (do (keeps? "sample" beta "0.5") false) ([err] (string/find "invalid sample" err)))
        "a mistake in the sample is refused")

(assert (keeps? "field" api "group=plat*"))
(assert (not (keeps? "field" api "group=web")))
(assert (keeps? "field" api "tier=1") "a number is compared as text")
(assert (keeps? "field" api "archived=false"))
(assert (not (keeps? "field" tool "group=*")) "a missing field does not match")
(assert (not (keeps? "field" api "group=*=x")) "the value starts at the first =")
(assert-error "field needs a KEY=GLOB pair" (keeps? "field" api "group"))

(each name ["vcs" "path" "url" "field"]
  (assert (string? (get-in builtin-filters/registry [name :doc]))
          (string name " has a doc")))

(end-suite)
