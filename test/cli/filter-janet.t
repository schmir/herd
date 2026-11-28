A Janet filter is a function that keeps an entry when it answers with a true
value. It needs no jp.

  $ . "$TESTDIR/setup.sh"
  $ two_repos
  $ cd "$HOME"
  $ mkdir nojp
  $ cat >"$CONFIG/config.jdn" <<'JDN'
  > {:filters {"platform" {:janet "(fn [entry] (= (entry \"group\") \"platform\"))"
  >                       :doc "Platform repositories"}
  >            "broken" {:janet "(fn [entry"}}}
  > JDN

  $ env PATH="$ROOT/nojp" "$HERD" list -f platform | sed "s|$ROOT|\$ROOT|g"
  missing\t$ROOT/home/src/api\t$ROOT/origins/api (esc)
  $ herd list -x platform
  missing\t$ROOT/home/src/web\t$ROOT/origins/web (esc)

A filter that does not compile fails with its name.

  $ herd list -f broken 2>&1 | grep -c 'filter "broken" is not valid Janet'
  1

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
  > {:filters {"web" "[?a]"}}
  > JDN
  $ herd list -f web 2>&1 | sed "s|$ROOT|\$ROOT|g"
  Configuration error: $ROOT/home/.config/herd/config.jdn: filter "web" is in :filters and in filter.janet
