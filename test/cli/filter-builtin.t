The built-in filters need no settings. They read the entries of the repository
lists, and take a glob after a colon.

  $ . "$TESTDIR/setup.sh"
  $ two_repos
  $ cd "$HOME"
  $ herd clone >/dev/null

  $ herd list -f 'path:src/a*'
  ok\t$ROOT/home/src/api\t$ROOT/origins/api (esc)
  $ herd list -x 'path:src/a*'
  ok\t$ROOT/home/src/web\t$ROOT/origins/web (esc)
  $ herd list -f 'url:**origins/w*'
  ok\t$ROOT/home/src/web\t$ROOT/origins/web (esc)
  $ herd list -f field:group=plat*
  ok\t$ROOT/home/src/api\t$ROOT/origins/api (esc)
  $ herd list -f vcs:git | wc -l | tr -d ' '
  2
  $ herd list -f vcs:jj
  No configured repository is left by filter "vcs:jj"
  $ herd list -f field:group
  Configuration error: $ROOT/home/.config/herd/repos.json: filter "field:group" failed: field needs KEY=GLOB
  [1]

vcs follows the default of the settings for an entry that sets none, and the
VCS of a row.

  $ cat >"$CONFIG/plain.json" <<JSON
  > [{"path": "src/plain", "ssh_url": "unused"}]
  > JSON
  $ herd list -f vcs:git -f 'path:src/p*'
  missing\t$ROOT/home/src/plain\tunused (esc)
  $ cat >"$CONFIG/config.jdn" <<'JDN'
  > {:checkout-defaults {:vcs "jj"}}
  > JDN
  $ herd list -f vcs:jj -f 'path:src/p*'
  missing\t$ROOT/home/src/plain\tunused (esc)
  $ herd list -f vcs:git -f 'path:src/p*'
  No configured repository is left by filters "vcs:git" and "path:src/p*"
  $ rm "$CONFIG/config.jdn" "$CONFIG/plain.json"

A user filter of the same name replaces the built-in one.

  $ cat >"$CONFIG/config.jdn" <<'JDN'
  > {:filters {"vcs" {:janet (fn [entry] false)}}}
  > JDN
  $ herd list -f vcs
  No configured repository is left by filter "vcs"
  $ rm "$CONFIG/config.jdn"
