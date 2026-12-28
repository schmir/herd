A filter can keep what any of several filters keeps, with :any. :use keeps what
all of them keep. The steps are written as -f and -x take them.

  $ . "$TESTDIR/setup.sh"
  $ two_repos
  $ cd "$HOME"
  $ cat >"$CONFIG/config.edn" <<'EDN'
  > {:filters {"api-or-jj" {:any ["path:src/a*" "vcs:jj"] :doc "The API, or what jj has"}
  >            "web-or-api" {:any ["path:src/w*" "path:src/a*"]}
  >            "platform" {:clj (fn [entry] (= (entry "group") "platform"))}
  >            "platform-or-web" {:any ["platform" "path:src/w*"]}
  >            "not-web" {:use ["platform-or-web" "!path:src/w*"]}}}
  > EDN
  $ herd list -f api-or-jj
  missing\t$ROOT/home/src/api\t$ROOT/origins/api (esc)
  $ herd list -x api-or-jj
  missing\t$ROOT/home/src/web\t$ROOT/origins/web (esc)
  $ herd list -f web-or-api
  missing\t$ROOT/home/src/api\t$ROOT/origins/api (esc)
  missing\t$ROOT/home/src/web\t$ROOT/origins/web (esc)

A step can be an exclusion, and :any and :use can use each other.

  $ herd list -f not-web
  missing\t$ROOT/home/src/api\t$ROOT/origins/api (esc)

A filter with :any takes no arguments, and completions show its :doc, or its
steps.

  $ herd list -f api-or-jj:x
  Configuration error: $ROOT/home/.config/herd/repos.json: filter "api-or-jj:x" takes no arguments
  [1]
  $ herd completions filters | grep -E '^(api-or-jj|web-or-api)'
  api-or-jj\tThe API, or what jj has (esc)
  web-or-api\tpath:src/w* or path:src/a* (esc)

A checkout row can use it in :use-filters.

  $ cat >"$CONFIG/config.edn" <<'EDN'
  > {:filters {"api-or-jj" {:any ["path:src/a*" "vcs:jj"]}}
  >  :checkouts [{:list "repos.json" :use-filters ["api-or-jj"]}]}
  > EDN
  $ herd list
  missing\t$ROOT/home/src/api\t$ROOT/origins/api (esc)

The steps are checked when the settings load.

  $ cat >"$CONFIG/config.edn" <<'EDN'
  > {:filters {"a" {:any ["nope"]}}}
  > EDN
  $ herd list 2>&1 | grep -c 'filter "a" names an unknown filter "nope"'
  1
  $ cat >"$CONFIG/config.edn" <<'EDN'
  > {:filters {"a" {:any ["b"]} "b" {:use ["a"]}}}
  > EDN
  $ herd list 2>&1 | grep -c 'filters use each other in a cycle'
  1
  $ cat >"$CONFIG/config.edn" <<'EDN'
  > {:filters {"a" {:any ["true"]}}}
  > EDN
  $ herd list 2>&1 | grep -c 'filter "a" names an unknown filter "true"'
  1
  $ cat >"$CONFIG/config.edn" <<'EDN'
  > {:filters {"a" {:any []}}}
  > EDN
  $ herd list 2>&1 | grep -c 'needs a non-empty vector of filter names in :any'
  1
  $ cat >"$CONFIG/config.edn" <<'EDN'
  > {:filters {"a" {:any ["path:x"] :use ["path:y"]}}}
  > EDN
  $ herd list 2>&1 | grep -c 'needs exactly one of'
  1
