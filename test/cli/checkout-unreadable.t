A directory that cannot be read is in the way of a clone, not an error. This
needs a user that the permissions bind, so it is skipped for one they do not.

  $ . "$TESTDIR/setup.sh"
  $ cd "$HOME"
  $ mkdir -p src/locked
  $ echo hello >src/locked/notes
  $ chmod 0 src/locked
  $ ls src/locked >/dev/null 2>&1 && exit 80; true
  $ echo '[{"path": "src/locked", "ssh_url": "u"}]' >"$CONFIG/repos.json"
  $ herd list
  blocked\t$ROOT/home/src/locked\tu (esc)
  $ herd clone
  \xe2\x9c\x97 $ROOT/home/src/locked (esc)
  ! holds something that is not a repository
  0 cloned, 0 already checked out, 1 blocked, 0 failed
  [1]
  $ chmod 755 src/locked
