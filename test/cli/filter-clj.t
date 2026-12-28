A Clojure filter is a function that keeps an entry when it answers with a true
value.

  $ . "$TESTDIR/setup.sh"
  $ two_repos
  $ cd "$HOME"
  $ cat >"$CONFIG/config.edn" <<'EDN'
  > {:filters {"platform" {:clj (fn [entry] (= (entry "group") "platform"))
  >                       :doc "Platform repositories"}
  >            "broken" {:clj (fn [entry] (no-such-function entry))}}}
  > EDN

  $ herd list -f platform | sed "s|$ROOT|\$ROOT|g"
  missing\t$ROOT/home/src/api\t$ROOT/origins/api (esc)
  $ herd list -x platform
  missing\t$ROOT/home/src/web\t$ROOT/origins/web (esc)

A filter can take arguments. NAME:ARG gives ARG to the function after the
entry, as a string, with the same separators as for the arguments of a command.

  $ cat >"$CONFIG/config.edn" <<'EDN'
  > {:filters {"group" {:clj (fn [entry name] (= (entry "group") name))}}}
  > EDN
  $ herd list -f group:platform | sed "s|$ROOT|\$ROOT|g"
  missing\t$ROOT/home/src/api\t$ROOT/origins/api (esc)
  $ herd list -x group:platform
  missing\t$ROOT/home/src/web\t$ROOT/origins/web (esc)
  $ herd list -f group 2>&1 | grep -c 'called with 0 arguments'
  1
  $ cat >"$CONFIG/config.edn" <<'EDN'
  > {:filters {"platform" {:clj (fn [entry] (= (entry "group") "platform"))
  >                       :doc "Platform repositories"}
  >            "broken" {:clj (fn [entry] (no-such-function entry))}}}
  > EDN

A filter that calls a function nobody defined fails with its name when it
runs, since clozy finds a global name at run time.

  $ herd list -f broken 2>&1 | grep -c 'filter "broken" failed: UndefinedGlobal: no-such-function'
  1

A filter is Clojure data in the settings file, so a form that is not complete
makes the whole settings file invalid, and a string is not a filter.

  $ cat >"$CONFIG/config.edn" <<'EDN'
  > {:filters {"broken" {:clj (fn [entry}}}
  > EDN
  $ herd list -f broken 2>&1 | head -1 | grep -c 'config.edn'
  1
  $ cat >"$CONFIG/config.edn" <<'EDN'
  > {:filters {"text" {:clj "(fn [entry] true)"}}}
  > EDN
  $ herd list -f text 2>&1 | sed "s|$ROOT|\$ROOT|g"
  Configuration error: $ROOT/home/.config/herd/config.edn: filter "text" needs a Clojure form in :clj, such as (fn [entry] ...), and not a string

The forms (define-filter NAME ...) of config.clj define the filters NAME.
herd finds them by running the file, which needs no config.edn.

  $ cat >"$CONFIG/config.clj" <<'CLJ'
  > (define-filter web
  >   "Keep the web repository."
  >   [entry]
  >   (= (entry "path") "src/web"))
  > (defn helper [entry] true)
  > CLJ
  $ rm "$CONFIG/config.edn"
  $ herd list -f web | sed "s|$ROOT|\$ROOT|g"
  missing\t$ROOT/home/src/web\t$ROOT/origins/web (esc)
  $ herd list -f helper
  "helper" is neither a configured filter nor a command; configured filters are "clean", "dirty", "field", "path", "sample", "url", "vcs", "web"
  [1]
  $ herd completions filters
  clean\tCheckouts with no changes that nobody has committed (esc)
  dirty\tCheckouts with changes that nobody has committed (esc)
  field\tRepositories with a field that matches the glob: field:KEY=GLOB (esc)
  path\tRepositories whose path matches the glob: path:team/* (esc)
  sample\tA stable share by clone URL: sample:PERCENT or sample:LOW:HIGH (esc)
  url\tRepositories with a clone URL that matches the glob: url:**github.com** (esc)
  vcs\tRepositories that use the VCS NAME: vcs:git or vcs:jj (esc)
  web\tKeep the web repository. (esc)

A config.clj that does not read is an error.

  $ cp "$CONFIG/config.clj" "$ROOT/config.clj.good"
  $ echo '(define-filter oops' >"$CONFIG/config.clj"
  $ herd list 2>&1 | sed "s|$ROOT|\$ROOT|g" | grep -c 'config.clj: ReadError: unexpected end of text'
  1
  $ cp "$ROOT/config.clj.good" "$CONFIG/config.clj"

herd reads config.edn and config.clj when both are there. The settings are
the data of config.edn, and the filters of both files are known.

  $ cat >"$CONFIG/config.edn" <<'EDN'
  > {:filters {"has-notes" {:sh "test -e NOTES" :doc "Has a NOTES file."}}}
  > EDN
  $ herd completions filters
  clean\tCheckouts with no changes that nobody has committed (esc)
  dirty\tCheckouts with changes that nobody has committed (esc)
  field\tRepositories with a field that matches the glob: field:KEY=GLOB (esc)
  has-notes\tHas a NOTES file. (esc)
  path\tRepositories whose path matches the glob: path:team/* (esc)
  sample\tA stable share by clone URL: sample:PERCENT or sample:LOW:HIGH (esc)
  url\tRepositories with a clone URL that matches the glob: url:**github.com** (esc)
  vcs\tRepositories that use the VCS NAME: vcs:git or vcs:jj (esc)
  web\tKeep the web repository. (esc)

A function configure in config.clj gets the data of config.edn, or an empty
map without it. What it returns is the settings, so it can compute
them.

  $ cat >>"$CONFIG/config.clj" <<'CLJ'
  > (def marker "NOTES")
  > (defn configure [settings]
  >   (merge settings
  >          {:filters {"has-marker" {:sh (str "test -e " marker)
  >                                   :doc (str "Has " marker ".")}}}))
  > CLJ
  $ rm "$CONFIG/config.edn"
  $ herd completions filters
  clean\tCheckouts with no changes that nobody has committed (esc)
  dirty\tCheckouts with changes that nobody has committed (esc)
  field\tRepositories with a field that matches the glob: field:KEY=GLOB (esc)
  has-marker\tHas NOTES. (esc)
  path\tRepositories whose path matches the glob: path:team/* (esc)
  sample\tA stable share by clone URL: sample:PERCENT or sample:LOW:HIGH (esc)
  url\tRepositories with a clone URL that matches the glob: url:**github.com** (esc)
  vcs\tRepositories that use the VCS NAME: vcs:git or vcs:jj (esc)
  web\tKeep the web repository. (esc)

The data reaches configure, which can keep or replace what it holds.

  $ cat >"$CONFIG/config.edn" <<'EDN'
  > {:filters {"has-notes" {:sh "test -e NOTES" :doc "Has a NOTES file."}}}
  > EDN
  $ cat >"$CONFIG/config.clj" <<'CLJ'
  > (defn configure [settings]
  >   (assoc settings :filters
  >          (merge (settings :filters) {"has-marker" {:sh "test -e MARKER"}})))
  > CLJ
  $ herd completions filters
  clean\tCheckouts with no changes that nobody has committed (esc)
  dirty\tCheckouts with changes that nobody has committed (esc)
  field\tRepositories with a field that matches the glob: field:KEY=GLOB (esc)
  has-marker\ttest -e MARKER (esc)
  has-notes\tHas a NOTES file. (esc)
  path\tRepositories whose path matches the glob: path:team/* (esc)
  sample\tA stable share by clone URL: sample:PERCENT or sample:LOW:HIGH (esc)
  url\tRepositories with a clone URL that matches the glob: url:**github.com** (esc)
  vcs\tRepositories that use the VCS NAME: vcs:git or vcs:jj (esc)

A configure that does not return a map is an error, named with the file.

  $ echo '(defn configure [settings] [])' >"$CONFIG/config.clj"
  $ herd list 2>&1 | sed "s|$ROOT|\$ROOT|g"
  Configuration error: $ROOT/home/.config/herd/config.clj: expected a map of settings

A name in :filters and in a define-filter form is an error.

  $ cat >"$CONFIG/config.edn" <<'EDN'
  > {:filters {"web" {:sh "true"}}}
  > EDN
  $ echo '(define-filter web [entry] true)' >"$CONFIG/config.clj"
  $ herd list -f web 2>&1 | sed "s|$ROOT|\$ROOT|g"
  Configuration error: $ROOT/home/.config/herd/config.edn: filter "web" is in :filters and defined with define-filter

A shell filter takes the arguments of -f NAME:ARG as $1, $2 and so on, and
:sh-git or :sh-jj says what to run for a VCS.

  $ rm "$CONFIG/config.clj"
  $ herd clone >/dev/null 2>&1
  $ echo notes >src/api/NOTES
  $ cat >"$CONFIG/config.edn" <<'EDN'
  > {:filters
  >  {"has-file" {:sh "test -e \"$1\"" :doc "Has the file NAME."}
  >   "says" {:sh "test \"$(cat \"$1\")\" = \"$2\"" :doc "A file NAME holds the text TEXT."}
  >   "git?" {:sh-git "git rev-parse --git-dir" :doc "Is a Git checkout."}}}
  > EDN
  $ herd list -f has-file:NOTES | sed "s|$ROOT|\$ROOT|g"
  ok\t$ROOT/home/src/api\t$ROOT/origins/api (esc)
  $ herd list -x has-file:NOTES | sed "s|$ROOT|\$ROOT|g"
  ok\t$ROOT/home/src/web\t$ROOT/origins/web (esc)
  $ herd list -f "says:NOTES notes" | sed "s|$ROOT|\$ROOT|g"
  ok\t$ROOT/home/src/api\t$ROOT/origins/api (esc)
  $ herd list -f "says:NOTES other"
  No repository is left of the 2 selected by -f
  $ herd list -f says:::NOTES:::notes | sed "s|$ROOT|\$ROOT|g"
  ok\t$ROOT/home/src/api\t$ROOT/origins/api (esc)
  $ herd list -f git? | sed "s|$ROOT|\$ROOT|g"
  ok\t$ROOT/home/src/api\t$ROOT/origins/api (esc)
  ok\t$ROOT/home/src/web\t$ROOT/origins/web (esc)
  $ herd completions filters
  clean\tCheckouts with no changes that nobody has committed (esc)
  dirty\tCheckouts with changes that nobody has committed (esc)
  field\tRepositories with a field that matches the glob: field:KEY=GLOB (esc)
  git?\tIs a Git checkout. (esc)
  has-file\tHas the file NAME. (esc)
  path\tRepositories whose path matches the glob: path:team/* (esc)
  sample\tA stable share by clone URL: sample:PERCENT or sample:LOW:HIGH (esc)
  says\tA file NAME holds the text TEXT. (esc)
  url\tRepositories with a clone URL that matches the glob: url:**github.com** (esc)
  vcs\tRepositories that use the VCS NAME: vcs:git or vcs:jj (esc)
