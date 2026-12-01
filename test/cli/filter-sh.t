Filters can be shell commands as well as Janet functions.

  $ . "$TESTDIR/setup.sh"
  $ two_repos
  $ cd "$HOME"

A filter can also be a shell command, and the two kinds mix under -f. The
Janet ones narrow the lists first, and the commands run in what is left.

  $ cat >"$CONFIG/config.jdn" <<'EOF'
  > {:filters {"platform" {:janet (fn [e] (= (e "group") "platform"))}
  >            "has-marker" {:sh "test -f marker"}}}
  > EOF
  $ herd clone >/dev/null
  $ touch src/api/marker
  $ herd list -f has-marker -f platform
  ok\t$ROOT/home/src/api\t$ROOT/origins/api (esc)
  $ touch src/web/marker
  $ herd list -f has-marker
  ok\t$ROOT/home/src/api\t$ROOT/origins/api (esc)
  ok\t$ROOT/home/src/web\t$ROOT/origins/web (esc)
  $ herd list -f platform -f has-marker
  ok\t$ROOT/home/src/api\t$ROOT/origins/api (esc)


A named command filter takes arguments after a colon. They are its $1, $2 and
so on. Here nothing but the first checkout has both files.

  $ cat >"$CONFIG/config.jdn" <<'EOF'
  > {:filters {"has-file" {:sh "test -f \"$1\" && test -f \"${2:-$1}\""}}}
  > EOF
  $ touch src/api/a src/api/b src/web/a
  $ herd list -f has-file:::a:::b
  ok\t$ROOT/home/src/api\t$ROOT/origins/api (esc)
  $ herd list -f has-file:a
  ok\t$ROOT/home/src/api\t$ROOT/origins/api (esc)
  ok\t$ROOT/home/src/web\t$ROOT/origins/web (esc)
  $ herd list -f 'has-file:a b'
  ok\t$ROOT/home/src/api\t$ROOT/origins/api (esc)

A longer run of colons lets one argument hold a space, and -x passes the
arguments on as -f does. Only the second checkout has a file named "a b".

  $ touch "src/web/a b"
  $ herd list -x 'has-file:::a b'
  ok\t$ROOT/home/src/api\t$ROOT/origins/api (esc)
  $ herd list -f 'has-file:a b'
  ok\t$ROOT/home/src/api\t$ROOT/origins/api (esc)
  $ rm "src/web/a b"
  $ cat >"$CONFIG/config.jdn" <<'EOF'
  > {:filters {"platform" {:janet (fn [e] (= (e "group") "platform"))}
  >            "has-marker" {:sh "test -f marker"}}}
  > EOF
  $ rm src/api/a src/api/b src/web/a


list runs the filter commands :jobs at a time. With one, each holds a lock
the other would fail to take if they overlapped. The filters dirty and clean run the same way.

  $ cp "$CONFIG/config.jdn" "$CONFIG/config.jdn.saved"
  $ echo '{:jobs 1}' >"$CONFIG/config.jdn"
  $ herd list -f 'mkdir "$HOME/lock" && sleep 0.2 && rmdir "$HOME/lock"'
  ok\t$ROOT/home/src/api\t$ROOT/origins/api (esc)
  ok\t$ROOT/home/src/web\t$ROOT/origins/web (esc)
  $ mv "$CONFIG/config.jdn.saved" "$CONFIG/config.jdn"

-x keeps the repositories a filter leaves out, of either kind, and of a
command given in place of a name.

  $ rm src/web/marker
  $ herd list -x has-marker
  ok\t$ROOT/home/src/web\t$ROOT/origins/web (esc)
  $ herd list -x 'test -f marker'
  ok\t$ROOT/home/src/web\t$ROOT/origins/web (esc)
  $ herd list -x platform
  ok\t$ROOT/home/src/web\t$ROOT/origins/web (esc)
  $ herd list --exclude platform -x has-marker
  ok\t$ROOT/home/src/web\t$ROOT/origins/web (esc)
  $ herd list -f platform -x has-marker
  No repository is left of the 1 selected by -x

clone has no checkout to run an excluded command in either.

  $ herd clone -x has-marker
  usage error: clone can only use the list filters in :filters, and "has-marker" is not one
  [1]

A shell filter can hold a command for each VCS, as a custom command does with
:command-git and :command-jj. A repository whose VCS has no command does not
pass. The command can read HERD_REPO_URL and HERD_REPO_VCS.

  $ cat >"$CONFIG/config.jdn" <<'EOF'
  > {:filters {"per-vcs" {:sh-git "test -f marker" :sh-jj "false"}
  >            "jj-only" {:sh-jj "true"}
  >            "url" {:sh-git "test \"$HERD_REPO_URL\" = \"$1\""}}}
  > EOF
  $ herd list -f per-vcs
  ok\t$ROOT/home/src/api\t$ROOT/origins/api (esc)
  $ herd list -f jj-only
  No repository is left of the 2 selected by -f
  $ herd list -f "url:$ROOT/origins/web"
  ok\t$ROOT/home/src/web\t$ROOT/origins/web (esc)
