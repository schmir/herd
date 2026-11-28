Filters select repositories by what their entries say, through jp.

  $ command -v jp > /dev/null || exit 80
  $ . "$TESTDIR/setup.sh"
  $ two_repos
  $ cd "$HOME"

  $ cat >"$CONFIG/config.jdn" <<'EOF'
  > {:filters {"platform" "[?group=='platform']"
  >            "none" "[?group=='none']"}}
  > EOF

  $ herd list -f platform
  missing\t$ROOT/home/src/api\t$ROOT/origins/api (esc)

Filters narrow one after the other.

  $ herd list -f platform -f none
  No configured repository is left by .* (re)

-x keeps what a filter leaves out, and mixes with -f in the order given.

  $ herd list -x platform
  missing\t$ROOT/home/src/web\t$ROOT/origins/web (esc)
  $ herd list -x platform -x none
  missing\t$ROOT/home/src/web\t$ROOT/origins/web (esc)
  $ herd list -f platform -x platform
  No configured repository is left by filters "platform" and not "platform"
  $ herd list -x nope
  "nope" is neither a configured filter nor a command; configured filters are "none", "platform"
  [1]

A name that is neither a filter nor a program is reported, with the filters
there are.

  $ herd list -f nope
  "nope" is neither a configured filter nor a command; configured filters are "none", "platform"
  [1]

A program is taken to be a shell command. It runs in the checkouts, and
nothing is checked out yet, so nothing is left.

  $ herd list -f true
  No repository is left of the 2 selected by -f

clone takes a filter that narrows the lists, and leaves the rest uncloned.

  $ herd clone -j 1 -f platform
  Clone complete: $ROOT/home/src/api
  1 cloned, 0 already checked out, 0 blocked, 0 failed
  $ ls src
  api
  $ rm -rf src

A row's :use-filters applies to its own list.

  $ cat >"$CONFIG/config.jdn" <<'EOF'
  > {:filters {"platform" "[?group=='platform']"}
  >  :checkouts [{:list "repos.json" :use-filters ["platform"]}]}
  > EOF
  $ herd list
  missing\t$ROOT/home/src/api\t$ROOT/origins/api (esc)
  $ herd clone -j 1
  Clone complete: $ROOT/home/src/api
  1 cloned, 0 already checked out, 0 blocked, 0 failed

:use-filters in :checkout-defaults applies to a list with no row of its own,
and to a row that does not say. A row's own value replaces it, and [] clears
it.

  $ cat >"$CONFIG/config.jdn" <<'EOF'
  > {:filters {"platform" "[?group=='platform']" "web" "[?path=='src/web']"}
  >  :checkout-defaults {:use-filters ["platform"]}}
  > EOF
  $ herd list
  ok\t$ROOT/home/src/api\t$ROOT/origins/api (esc)
  $ cat >"$CONFIG/config.jdn" <<'EOF'
  > {:filters {"platform" "[?group=='platform']" "web" "[?path=='src/web']"}
  >  :checkout-defaults {:use-filters ["platform"]}
  >  :checkouts [{:list "repos.json"}]}
  > EOF
  $ herd list
  ok\t$ROOT/home/src/api\t$ROOT/origins/api (esc)
  $ cat >"$CONFIG/config.jdn" <<'EOF'
  > {:filters {"platform" "[?group=='platform']" "web" "[?path=='src/web']"}
  >  :checkout-defaults {:use-filters ["platform"]}
  >  :checkouts [{:list "repos.json" :use-filters ["web"]}]}
  > EOF
  $ herd list
  missing\t$ROOT/home/src/web\t$ROOT/origins/web (esc)
  $ cat >"$CONFIG/config.jdn" <<'EOF'
  > {:filters {"platform" "[?group=='platform']"}
  >  :checkout-defaults {:use-filters ["platform"]}
  >  :checkouts [{:list "repos.json" :use-filters []}]}
  > EOF
  $ herd list
  ok\t$ROOT/home/src/api\t$ROOT/origins/api (esc)
  missing\t$ROOT/home/src/web\t$ROOT/origins/web (esc)

A filter has to select an array; an expression that is not a filter
answers null, which is refused rather than read as selecting nothing.

  $ cat >"$CONFIG/config.jdn" <<'EOF'
  > {:filters {"bare" "path" "broken" "[?" "group" "[?starts_with(group, 'p')]"}}
  > EOF
  $ herd list -f bare
  Configuration error: $ROOT/home/.config/herd/repos.json: filter "bare" did not select an array of repositories
  [1]

A filter jp rejects is named, with what jp said.

  $ herd list -f broken
  Configuration error: $ROOT/home/.config/herd/repos.json: filter "broken" failed: SyntaxError: Incomplete expression
  [?
    ^
  a filter named with -f or -x is applied to every configured list, and a field a list does not carry reads as null, which most JMESPath functions reject rather than treat as no match; naming it as `field || ''` gives them a string to work with
  [1]

A filter named with -f is applied to every list, including ones it was not
written for, and says so when it fails there.

  $ echo '[{"path": "src/docs", "ssh_url": "docs"}]' >"$CONFIG/more.json"
  $ herd list -f group
  Configuration error: $ROOT/home/.config/herd/more.json: filter "group" failed: Error evaluating JMESPath expression: Invalid type for: <nil>, expected: []jmespath.jpType{"string"}
  a filter named with -f or -x is applied to every configured list, and a field a list does not carry reads as null, which most JMESPath functions reject rather than treat as no match; naming it as `field || ''` gives them a string to work with
  [1]
  $ rm "$CONFIG/more.json"

Without jp, a filter cannot run, and says what it needs. Naming no filter
needs no jp.

  $ mkdir nojp
  $ env PATH="$ROOT/nojp" "$HERD" list -f bare 2>&1 | sed "s|$ROOT|\$ROOT|g"
  Configuration error: $ROOT/home/.config/herd/repos.json: filter "bare" needs jp on PATH
  $ env PATH="$ROOT/nojp" "$HERD" list 2>&1 | sed "s|$ROOT|\$ROOT|g"
  ok\t$ROOT/home/src/api\t$ROOT/origins/api (esc)
  missing\t$ROOT/home/src/web\t$ROOT/origins/web (esc)

Filters run as a pipeline, in the order named: the first of the active
repositories is not the first repository kept if it is active.

  $ cat >"$CONFIG/repos.json" <<EOF
  > [{"path": "one", "ssh_url": "u", "active": false, "tier": 1},
  >  {"path": "two", "ssh_url": "u", "active": true, "tier": 1}]
  > EOF
  $ cat >"$CONFIG/config.jdn" <<'EOF'
  > {:filters {"active" "[?active]" "tier" "[?tier == `1`]" "first" "[0:1]"}}
  > EOF
  $ herd list -f active -f tier
  missing\t$ROOT/home/two\tu (esc)
  $ herd list -f tier -f active
  missing\t$ROOT/home/two\tu (esc)
  $ herd list -f active -f first
  missing\t$ROOT/home/two\tu (esc)
  $ herd list -f first -f active
  No configured repository is left by filters "first" and "active"

A list may carry entries that are not repositories, as long as a row's
filter removes them; unfiltered, they are errors.

  $ cat >"$CONFIG/repos.json" <<'EOF'
  > [{"path": "a", "ssh_url": "a-url", "group": "src"},
  >  {"path": "org/b", "ssh_url": "b-url", "group": "vendor"},
  >  {"note": "not a repository at all"}]
  > EOF
  $ cat >"$CONFIG/config.jdn" <<'EOF'
  > {:filters {"src" "[?group=='src']" "vendor" "[?group=='vendor']"}
  >  :checkouts [{:list "repos.json" :anchor "src" :use-filters ["src"]}
  >              {:list "repos.json" :anchor "vendor" :use-filters ["vendor"]
  >               :strip-components 1}]}
  > EOF
  $ herd list -a -C /
  missing\t$ROOT/home/src/a\ta-url (esc)
  missing\t$ROOT/home/vendor/b\tb-url (esc)
  $ herd list -a -C / -f vendor
  missing\t$ROOT/home/vendor/b\tb-url (esc)
  $ echo '{:checkouts [{:list "repos.json"}]}' >"$CONFIG/config.jdn"
  $ herd list -a -C /
  Configuration error: $ROOT/home/.config/herd/repos.json: entry 2 needs a string "path"
  [1]

-x passes on a field named "null" as a key, not as a JSON null.

  $ cat >"$CONFIG/repos.json" <<'EOF'
  > [{"path": "a", "ssh_url": "a-url", "null": 1},
  >  {"path": "b", "ssh_url": "b-url", "group": "drop"}]
  > EOF
  $ cat >"$CONFIG/config.jdn" <<'EOF'
  > {:filters {"drop" "[?group=='drop']"}}
  > EOF
  $ herd list -a -C / -x drop
  missing\t$ROOT/home/a\ta-url (esc)

A list far larger than a pipe holds is filtered all the same, whether the
filter reads all of it or none.

  $ awk 'BEGIN {
  >   printf "["
  >   for (i = 0; i < 20000; i++) {
  >     if (i) printf ","
  >     printf "{\"path\": \"r%d\", \"ssh_url\": \"u%d\", \"group\": \"%s\"}", i, i, (i % 2 ? "odd" : "even")
  >   }
  >   print "]"
  > }' >"$CONFIG/repos.json"
  $ cat >"$CONFIG/config.jdn" <<'EOF2'
  > {:filters {"odd" "[?group=='odd']" "first" "[0:1]" "none" "`[]`"}}
  > EOF2
  $ herd list -a -C / -f odd | wc -l | tr -d ' '
  10000
  $ herd list -a -C / -x odd | wc -l | tr -d ' '
  10000
  $ herd list -a -C / -f first | cut -f2
  $ROOT/home/r0
  $ herd list -a -C / -f none
  No configured repository is left by filter "none"
