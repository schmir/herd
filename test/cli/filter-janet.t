A Janet filter is a function that keeps an entry when it answers with a true
value.

  $ . "$TESTDIR/setup.sh"
  $ two_repos
  $ cd "$HOME"
  $ cat >"$CONFIG/config.jdn" <<'JDN'
  > {:filters {"platform" {:janet (fn [entry] (= (entry "group") "platform"))
  >                       :doc "Platform repositories"}
  >            "broken" {:janet (fn [entry] (no-such-function entry))}}}
  > JDN

  $ herd list -f platform | sed "s|$ROOT|\$ROOT|g"
  missing\t$ROOT/home/src/api\t$ROOT/origins/api (esc)
  $ herd list -x platform
  missing\t$ROOT/home/src/web\t$ROOT/origins/web (esc)

A filter can take arguments. NAME:ARG gives ARG to the function after the
entry, as a string, with the same separators as for the arguments of a command.

  $ cat >"$CONFIG/config.jdn" <<'JDN'
  > {:filters {"group" {:janet (fn [entry name] (= (entry "group") name))}}}
  > JDN
  $ herd list -f group:platform | sed "s|$ROOT|\$ROOT|g"
  missing\t$ROOT/home/src/api\t$ROOT/origins/api (esc)
  $ herd list -x group:platform
  missing\t$ROOT/home/src/web\t$ROOT/origins/web (esc)
  $ herd list -f group 2>&1 | grep -c 'called with 0 arguments'
  1
  $ cat >"$CONFIG/config.jdn" <<'JDN'
  > {:filters {"platform" {:janet (fn [entry] (= (entry "group") "platform"))
  >                       :doc "Platform repositories"}
  >            "broken" {:janet (fn [entry] (no-such-function entry))}}}
  > JDN

A filter that does not compile fails with its name.

  $ herd list -f broken 2>&1 | grep -c 'filter "broken" failed to compile'
  1

A filter is Janet data in the settings file, so a form that is not complete
makes the whole settings file invalid, and a string is not a filter.

  $ cat >"$CONFIG/config.jdn" <<'JDN'
  > {:filters {"broken" {:janet (fn [entry}}}
  > JDN
  $ herd list -f broken 2>&1 | head -1 | grep -c 'config.jdn'
  1
  $ cat >"$CONFIG/config.jdn" <<'JDN'
  > {:filters {"text" {:janet "(fn [entry] true)"}}}
  > JDN
  $ herd list -f text 2>&1 | sed "s|$ROOT|\$ROOT|g"
  Configuration error: $ROOT/home/.config/herd/config.jdn: filter "text" needs a Janet form in :janet, such as (fn [entry] ...), and not a string

The forms (define-filter NAME ...) of config.janet define the filters NAME.
herd finds them by running the file, which needs no config.jdn.

  $ cat >"$CONFIG/config.janet" <<'JANET'
  > (define-filter web
  >   "Keep the web repository."
  >   [entry]
  >   (= (entry "path") "src/web"))
  > (defn helper [entry] true)
  > JANET
  $ rm "$CONFIG/config.jdn"
  $ herd list -f web | sed "s|$ROOT|\$ROOT|g"
  missing\t$ROOT/home/src/web\t$ROOT/origins/web (esc)
  $ herd list -f helper
  "helper" is neither a configured filter nor a command; configured filters are "clean", "dirty", "field", "path", "sample", "url", "vcs", "web"
  [1]
  $ herd completions filters
  clean\tCheckouts without uncommitted changes (esc)
  dirty\tCheckouts with uncommitted changes (esc)
  field\tRepositories with a field that matches the glob: field:KEY=GLOB (esc)
  path\tRepositories whose path matches the glob: path:team/* (esc)
  sample\tA stable share by clone URL hash: sample:PERCENT or sample:LOW:HIGH (esc)
  url\tRepositories with a clone URL that matches the glob: url:**github.com** (esc)
  vcs\tRepositories that use the VCS NAME: vcs:git or vcs:jj (esc)
  web\tKeep the web repository. (esc)

A config.janet that does not read is an error.

  $ cp "$CONFIG/config.janet" "$ROOT/config.janet.good"
  $ echo '(define-filter oops' >"$CONFIG/config.janet"
  $ herd list 2>&1 | sed "s|$ROOT|\$ROOT|g" | grep -c 'config.janet: unexpected end of source'
  1
  $ cp "$ROOT/config.janet.good" "$CONFIG/config.janet"

herd reads config.jdn and config.janet when both are there. The settings are
the data of config.jdn, and the filters of both files are known.

  $ cat >"$CONFIG/config.jdn" <<'JDN'
  > {:filters {"has-notes" {:sh "test -e NOTES" :doc "Has a NOTES file."}}}
  > JDN
  $ herd completions filters
  clean\tCheckouts without uncommitted changes (esc)
  dirty\tCheckouts with uncommitted changes (esc)
  field\tRepositories with a field that matches the glob: field:KEY=GLOB (esc)
  has-notes\tHas a NOTES file. (esc)
  path\tRepositories whose path matches the glob: path:team/* (esc)
  sample\tA stable share by clone URL hash: sample:PERCENT or sample:LOW:HIGH (esc)
  url\tRepositories with a clone URL that matches the glob: url:**github.com** (esc)
  vcs\tRepositories that use the VCS NAME: vcs:git or vcs:jj (esc)
  web\tKeep the web repository. (esc)

A function configure in config.janet gets the data of config.jdn, or an empty
dictionary without it. What it returns is the settings, so it can compute
them.

  $ cat >>"$CONFIG/config.janet" <<'JANET'
  > (def marker "NOTES")
  > (defn configure [settings]
  >   (merge settings
  >          {:filters {"has-marker" {:sh (string "test -e " marker)
  >                                   :doc (string "Has " marker ".")}}}))
  > JANET
  $ rm "$CONFIG/config.jdn"
  $ herd completions filters
  clean\tCheckouts without uncommitted changes (esc)
  dirty\tCheckouts with uncommitted changes (esc)
  field\tRepositories with a field that matches the glob: field:KEY=GLOB (esc)
  has-marker\tHas NOTES. (esc)
  path\tRepositories whose path matches the glob: path:team/* (esc)
  sample\tA stable share by clone URL hash: sample:PERCENT or sample:LOW:HIGH (esc)
  url\tRepositories with a clone URL that matches the glob: url:**github.com** (esc)
  vcs\tRepositories that use the VCS NAME: vcs:git or vcs:jj (esc)
  web\tKeep the web repository. (esc)

The data reaches configure, which can keep or replace what it holds.

  $ cat >"$CONFIG/config.jdn" <<'JDN'
  > {:filters {"has-notes" {:sh "test -e NOTES" :doc "Has a NOTES file."}}}
  > JDN
  $ cat >"$CONFIG/config.janet" <<'JANET'
  > (defn configure [settings]
  >   (put (merge settings) :filters
  >        (merge (settings :filters) {"has-marker" {:sh "test -e MARKER"}})))
  > JANET
  $ herd completions filters
  clean\tCheckouts without uncommitted changes (esc)
  dirty\tCheckouts with uncommitted changes (esc)
  field\tRepositories with a field that matches the glob: field:KEY=GLOB (esc)
  has-marker\ttest -e MARKER (esc)
  has-notes\tHas a NOTES file. (esc)
  path\tRepositories whose path matches the glob: path:team/* (esc)
  sample\tA stable share by clone URL hash: sample:PERCENT or sample:LOW:HIGH (esc)
  url\tRepositories with a clone URL that matches the glob: url:**github.com** (esc)
  vcs\tRepositories that use the VCS NAME: vcs:git or vcs:jj (esc)

A configure that does not return a dictionary is an error, named with the file.

  $ echo '(defn configure [settings] [])' >"$CONFIG/config.janet"
  $ herd list 2>&1 | sed "s|$ROOT|\$ROOT|g"
  Configuration error: $ROOT/home/.config/herd/config.janet: expected a dictionary of settings

A name in :filters and in a define-filter form is an error.

  $ cat >"$CONFIG/config.jdn" <<'JDN'
  > {:filters {"web" {:sh "true"}}}
  > JDN
  $ echo '(define-filter web [entry] true)' >"$CONFIG/config.janet"
  $ herd list -f web 2>&1 | sed "s|$ROOT|\$ROOT|g"
  Configuration error: $ROOT/home/.config/herd/config.jdn: filter "web" is in :filters and defined with define-filter

A shell filter takes the arguments of -f NAME:ARG as $1, $2 and so on, and
:sh-git or :sh-jj says what to run for a VCS.

  $ rm "$CONFIG/config.janet"
  $ herd clone >/dev/null 2>&1
  $ echo notes >src/api/NOTES
  $ cat >"$CONFIG/config.jdn" <<'JDN'
  > {:filters
  >  {"has-file" {:sh `test -e "$1"` :doc "Has the file NAME."}
  >   "says" {:sh `test "$(cat "$1")" = "$2"` :doc "A file NAME holds the text TEXT."}
  >   "git?" {:sh-git "git rev-parse --git-dir" :doc "Is a Git checkout."}}}
  > JDN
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
  clean\tCheckouts without uncommitted changes (esc)
  dirty\tCheckouts with uncommitted changes (esc)
  field\tRepositories with a field that matches the glob: field:KEY=GLOB (esc)
  git?\tIs a Git checkout. (esc)
  has-file\tHas the file NAME. (esc)
  path\tRepositories whose path matches the glob: path:team/* (esc)
  sample\tA stable share by clone URL hash: sample:PERCENT or sample:LOW:HIGH (esc)
  says\tA file NAME holds the text TEXT. (esc)
  url\tRepositories with a clone URL that matches the glob: url:**github.com** (esc)
  vcs\tRepositories that use the VCS NAME: vcs:git or vcs:jj (esc)
