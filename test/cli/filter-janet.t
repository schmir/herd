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

The forms (define-filter NAME ...) of filter.janet beside the settings file
define the filters NAME. herd finds them without running the file.

  $ cat >"$CONFIG/filter.janet" <<'JANET'
  > (define-filter web
  >   "Keep the web repository."
  >   [entry]
  >   (= (entry "path") "src/web"))
  > (defn helper [entry] true)
  > JANET
  $ cat >"$CONFIG/config.jdn" <<'JDN'
  > {}
  > JDN
  $ herd list -f web | sed "s|$ROOT|\$ROOT|g"
  missing\t$ROOT/home/src/web\t$ROOT/origins/web (esc)
  $ herd list -f helper
  "helper" is neither a configured filter nor a command; configured filters are "web"
  [1]
  $ herd completions filters
  web\tKeep the web repository. (esc)

A name in both files is an error.

  $ cat >"$CONFIG/config.jdn" <<'JDN'
  > {:filters {"web" {:sh "true"}}}
  > JDN
  $ herd list -f web 2>&1 | sed "s|$ROOT|\$ROOT|g"
  Configuration error: $ROOT/home/.config/herd/config.jdn: filter "web" is in :filters and in filter.janet
