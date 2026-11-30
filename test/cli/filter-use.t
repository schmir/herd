A filter can be defined in terms of other filters, with :use. It stands for
those steps run in order, which are written as -f and -x take them.

  $ . "$TESTDIR/setup.sh"
  $ two_repos
  $ cd "$HOME"
  $ cat >"$CONFIG/config.jdn" <<'JDN'
  > {:filters {"api" {:use ["path:src/a*"] :doc "The API repository"}
  >            "platform" {:janet (fn [entry] (= (entry "group") "platform"))}
  >            "platform-git" {:use ["platform" "vcs:git"]}
  >            "not-api" {:use ["!api"]}
  >            "outer" {:use ["platform-git" "!field:group=web"]}}}
  > JDN
  $ herd list -f api
  missing\t$ROOT/home/src/api\t$ROOT/origins/api (esc)
  $ herd list -x api
  missing\t$ROOT/home/src/web\t$ROOT/origins/web (esc)

Steps run in order, aliases can use aliases, and -x keeps what the whole
run leaves out.

  $ herd list -f platform-git
  missing\t$ROOT/home/src/api\t$ROOT/origins/api (esc)
  $ herd list -x platform-git
  missing\t$ROOT/home/src/web\t$ROOT/origins/web (esc)
  $ herd list -f outer
  missing\t$ROOT/home/src/api\t$ROOT/origins/api (esc)
  $ herd list -f not-api
  missing\t$ROOT/home/src/web\t$ROOT/origins/web (esc)
  $ herd list -f api -f not-api
  No configured repository is left by filters "api" and "not-api"

A filter with :use takes no arguments, and completions show its :doc, or its
steps.

  $ herd list -f api:x
  Configuration error: $ROOT/home/.config/herd/repos.json: filter "api:x" takes no arguments
  [1]
  $ herd completions filters | grep -E '^(api|platform-git)'
  api\tThe API repository (esc)
  platform-git\tplatform vcs:git (esc)

A checkout row can use it in :use-filters.

  $ cat >"$CONFIG/config.jdn" <<'JDN'
  > {:filters {"api" {:use ["path:src/a*"]}}
  >  :checkouts [{:list "repos.json" :use-filters ["api"]}]}
  > JDN
  $ herd list
  missing\t$ROOT/home/src/api\t$ROOT/origins/api (esc)

The steps are checked when the settings load.

  $ cat >"$CONFIG/config.jdn" <<'JDN'
  > {:filters {"a" {:use ["nope"]}}}
  > JDN
  $ herd list 2>&1 | grep -c 'filter "a" names an unknown filter "nope"'
  1
  $ cat >"$CONFIG/config.jdn" <<'JDN'
  > {:filters {"a" {:use ["b"]} "b" {:use ["a"]}}}
  > JDN
  $ herd list 2>&1 | grep -c 'filters use each other in a cycle'
  1
  $ cat >"$CONFIG/config.jdn" <<'JDN'
  > {:filters {"a" {:use ["a"]}}}
  > JDN
  $ herd list 2>&1 | grep -c 'in a cycle'
  1
  $ cat >"$CONFIG/config.jdn" <<'JDN'
  > {:filters {"a" {:use ["true"]}}}
  > JDN
  $ herd list 2>&1 | grep -c 'filter "a" names an unknown filter "true"'
  1
  $ cat >"$CONFIG/config.jdn" <<'JDN'
  > {:filters {"a" {:use []}}}
  > JDN
  $ herd list 2>&1 | grep -c 'needs a non-empty array of filter names in :use'
  1
  $ cat >"$CONFIG/config.jdn" <<'JDN'
  > {:filters {"a" {:use ["path:x"] :sh "true"}}}
  > JDN
  $ herd list 2>&1 | grep -c 'needs exactly one of'
  1
