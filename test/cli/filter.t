Filters select repositories by what their entries say.

  $ . "$TESTDIR/setup.sh"
  $ two_repos
  $ cd "$HOME"

  $ cat >"$CONFIG/config.jdn" <<'EOF'
  > {:filters {"platform" {:janet (fn [e] (= (e "group") "platform"))}
  >            "none" {:janet (fn [e] (= (e "group") "none"))}}}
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
  "nope" is neither a configured filter nor a command; configured filters are "clean", "dirty", "field", "none", "path", "platform", "sample", "url", "vcs"
  [1]

A name that is neither a filter nor a program is reported, with the filters
there are.

  $ herd list -f nope
  "nope" is neither a configured filter nor a command; configured filters are "clean", "dirty", "field", "none", "path", "platform", "sample", "url", "vcs"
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
  > {:filters {"platform" {:janet (fn [e] (= (e "group") "platform"))}}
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
  > {:filters {"platform" {:janet (fn [e] (= (e "group") "platform"))} "web" {:janet (fn [e] (= (e "path") "src/web"))}}
  >  :checkout-defaults {:use-filters ["platform"]}}
  > EOF
  $ herd list
  ok\t$ROOT/home/src/api\t$ROOT/origins/api (esc)
  $ cat >"$CONFIG/config.jdn" <<'EOF'
  > {:filters {"platform" {:janet (fn [e] (= (e "group") "platform"))} "web" {:janet (fn [e] (= (e "path") "src/web"))}}
  >  :checkout-defaults {:use-filters ["platform"]}
  >  :checkouts [{:list "repos.json"}]}
  > EOF
  $ herd list
  ok\t$ROOT/home/src/api\t$ROOT/origins/api (esc)
  $ cat >"$CONFIG/config.jdn" <<'EOF'
  > {:filters {"platform" {:janet (fn [e] (= (e "group") "platform"))} "web" {:janet (fn [e] (= (e "path") "src/web"))}}
  >  :checkout-defaults {:use-filters ["platform"]}
  >  :checkouts [{:list "repos.json" :use-filters ["web"]}]}
  > EOF
  $ herd list
  missing\t$ROOT/home/src/web\t$ROOT/origins/web (esc)
  $ cat >"$CONFIG/config.jdn" <<'EOF'
  > {:filters {"platform" {:janet (fn [e] (= (e "group") "platform"))}}
  >  :checkout-defaults {:use-filters ["platform"]}
  >  :checkouts [{:list "repos.json" :use-filters []}]}
  > EOF
  $ herd list
  ok\t$ROOT/home/src/api\t$ROOT/origins/api (esc)
  missing\t$ROOT/home/src/web\t$ROOT/origins/web (esc)

A row filter can take arguments, written after a colon as with -f, and "!"
in front of it excludes.

  $ cat >"$CONFIG/config.jdn" <<'EOF'
  > {:filters {"group" {:janet (fn [e name] (= (e "group") name))}}
  >  :checkouts [{:list "repos.json" :use-filters ["group:platform"]}]}
  > EOF
  $ herd list
  ok\t$ROOT/home/src/api\t$ROOT/origins/api (esc)
  $ cat >"$CONFIG/config.jdn" <<'EOF'
  > {:filters {"group" {:janet (fn [e name] (= (e "group") name))}}
  >  :checkouts [{:list "repos.json" :use-filters ["!group:platform"]}]}
  > EOF
  $ herd list
  missing\t$ROOT/home/src/web\t$ROOT/origins/web (esc)
  $ cat >"$CONFIG/config.jdn" <<'EOF'
  > {:filters {"group" {:janet (fn [e name] (= (e "group") name))}}
  >  :checkouts [{:list "repos.json" :use-filters ["group"]}]}
  > EOF
  $ herd list 2>&1 | grep -c 'called with 0 arguments'
  1

A filter that fails is named, with what went wrong. One that is not valid
Janet, or not a function, is refused in the same way.

  $ cat >"$CONFIG/config.jdn" <<'EOF'
  > {:filters {"boom" {:janet (fn [e] (error "boom"))}
  >            "broken" {:janet (fn [e] (no-such-function e))}
  >            "value" {:janet (+ 40 2)}}}
  > EOF
  $ herd list -f boom
  Configuration error: $ROOT/home/.config/herd/repos.json: filter "boom" failed: boom
  [1]
  $ herd list -f broken 2>&1 | grep -c 'filter "broken" failed to compile'
  1
  $ herd list -f value
  Configuration error: $ROOT/home/.config/herd/repos.json: filter "value" did not evaluate to a function
  [1]
  $ herd list
  ok\t$ROOT/home/src/api\t$ROOT/origins/api (esc)
  missing\t$ROOT/home/src/web\t$ROOT/origins/web (esc)

Filters run as a pipeline, in the order named.

  $ cat >"$CONFIG/repos.json" <<EOF
  > [{"path": "one", "ssh_url": "u", "active": false, "tier": 1},
  >  {"path": "two", "ssh_url": "u", "active": true, "tier": 1}]
  > EOF
  $ cat >"$CONFIG/config.jdn" <<'EOF'
  > {:filters {"active" {:janet (fn [e] (e "active"))} "tier" {:janet (fn [e] (= (e "tier") 1))}}}
  > EOF
  $ herd list -f active -f tier
  missing\t$ROOT/home/two\tu (esc)
  $ herd list -f tier -f active
  missing\t$ROOT/home/two\tu (esc)

A list may carry entries that are not repositories, as long as a row's
filter removes them; unfiltered, they are errors.

  $ cat >"$CONFIG/repos.json" <<'EOF'
  > [{"path": "a", "ssh_url": "a-url", "group": "src"},
  >  {"path": "org/b", "ssh_url": "b-url", "group": "vendor"},
  >  {"note": "not a repository at all"}]
  > EOF
  $ cat >"$CONFIG/config.jdn" <<'EOF'
  > {:filters {"src" {:janet (fn [e] (= (e "group") "src"))} "vendor" {:janet (fn [e] (= (e "group") "vendor"))}}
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
  > {:filters {"drop" {:janet (fn [e] (= (e "group") "drop"))}}}
  > EOF
  $ herd list -a -C / -x drop
  missing\t$ROOT/home/a\ta-url (esc)

A long list is filtered all the same.

  $ awk 'BEGIN {
  >   printf "["
  >   for (i = 0; i < 20000; i++) {
  >     if (i) printf ","
  >     printf "{\"path\": \"r%d\", \"ssh_url\": \"u%d\", \"group\": \"%s\"}", i, i, (i % 2 ? "odd" : "even")
  >   }
  >   print "]"
  > }' >"$CONFIG/repos.json"
  $ cat >"$CONFIG/config.jdn" <<'EOF2'
  > {:filters {"odd" {:janet (fn [e] (= (e "group") "odd"))} "none" {:janet (fn [e] false)}}}
  > EOF2
  $ herd list -a -C / -f odd | wc -l | tr -d ' '
  10000
  $ herd list -a -C / -x odd | wc -l | tr -d ' '
  10000
  $ herd list -a -C / -f none
  No configured repository is left by filter "none"
