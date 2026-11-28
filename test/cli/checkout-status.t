What counts as a checkout, for list and for finding the repositories no list
names.

  $ . "$TESTDIR/setup.sh"
  $ cd "$HOME"
  $ mkdir -p src/real src/emptydir src/plain
  $ git init -q src/real

A linked worktree or a submodule names its Git directory in a .git file, which
is as good as a .git directory.

  $ mkdir src/worktree
  $ echo "gitdir: /elsewhere" >src/worktree/.git
  $ cat >"$CONFIG/repos.json" <<'EOF'
  > [{"path": "src/worktree", "ssh_url": "u"}]
  > EOF
  $ herd list
  ok\t$ROOT/home/src/worktree\tu (esc)
  $ herd list --extra
  extra\t$ROOT/home/src/real\t (esc)

A link is followed. One to a repository is that repository, and one to an
empty directory is a place to clone into, not a repository that is there. A
directory with something else in it is in the way.

  $ ln -s real src/link-to-real
  $ ln -s emptydir src/link-to-empty
  $ echo hello >src/plain/notes
  $ cat >"$CONFIG/repos.json" <<'EOF'
  > [{"path": "src/link-to-real", "ssh_url": "u"},
  >  {"path": "src/link-to-empty", "ssh_url": "u"},
  >  {"path": "src/plain", "ssh_url": "u"},
  >  {"path": "src/emptydir", "ssh_url": "u"}]
  > EOF
  $ herd list
  ok\t$ROOT/home/src/link-to-real\tu (esc)
  missing\t$ROOT/home/src/link-to-empty\tu (esc)
  blocked\t$ROOT/home/src/plain\tu (esc)
  missing\t$ROOT/home/src/emptydir\tu (esc)

A repository that a list names through a link is not extra, and discovery
through links does not find it a second time.

  $ herd list --extra --follow-links
  extra\t$ROOT/home/src/worktree\t (esc)

Discovery goes no deeper into a repository, which holds the Git directories of
its submodules, nor into one of those.

  $ git init -q src/real/.git/modules/sub
  $ mkdir -p src/real/vendor && git init -q src/real/vendor/inner
  $ echo '[]' >"$CONFIG/repos.json"
  $ herd list --extra
  extra\t$ROOT/home/src/real\t (esc)
  extra\t$ROOT/home/src/worktree\t (esc)

A repository that Git cannot read is no state at all. It stops the selection
that needs it, and is named.

  $ mkdir src/broken
  $ echo garbage >src/broken/.git
  $ echo '[{"path": "src/broken", "ssh_url": "u"}]' >"$CONFIG/repos.json"
  $ herd list --dirty
  $ROOT/home/src/broken: git failed: fatal: invalid gitfile format: $ROOT/home/src/broken/.git
  Selection error: cannot check 1 repositories
  [1]
  $ herd list --clean
  $ROOT/home/src/broken: git failed: fatal: invalid gitfile format: $ROOT/home/src/broken/.git
  Selection error: cannot check 1 repositories
  [1]
  $ herd list
  ok\t$ROOT/home/src/broken\tu (esc)
