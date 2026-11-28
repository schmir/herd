clone checks a repository out beside its place and moves it there once it is
done. Where that place is, and what is already there, changes nothing about it.

  $ . "$TESTDIR/setup.sh"
  $ cd "$HOME"
  $ origin one
  $ cat >"$CONFIG/repos.json" <<EOF
  > [{"path": ".hidden", "ssh_url": "$ROOT/origins/one", "vcs": "git"},
  >  {"path": "linked", "ssh_url": "$ROOT/origins/one", "vcs": "git"},
  >  {"path": "left", "ssh_url": "$ROOT/origins/one", "vcs": "git"}]
  > EOF

A hidden place is cloned into like any other.

  $ herd clone -C .hidden
  Clone complete: $ROOT/home/.hidden
  1 cloned, 0 already checked out, 0 blocked, 0 failed
  $ git -C .hidden log --format=%s
  init

A link to an empty directory is cloned through, and stays a link.

  $ mkdir target
  $ ln -s target linked
  $ herd clone -C linked
  Clone complete: $ROOT/home/linked
  1 cloned, 0 already checked out, 0 blocked, 0 failed
  $ test -L linked && echo link
  link
  $ git -C target log --format=%s
  init

What an earlier clone left behind, as one that was killed does, does not stop
the next.

  $ mkdir -p .herd-clone-left/.git
  $ herd clone -C left
  Clone complete: $ROOT/home/left
  1 cloned, 0 already checked out, 0 blocked, 0 failed
  $ git -C left log --format=%s
  init
  $ ls -A | grep herd-clone || echo none
  none

A hidden place and the place it hides behind do not share a staging place.

  $ cat >"$CONFIG/repos.json" <<EOF
  > [{"path": "twin", "ssh_url": "$ROOT/origins/one", "vcs": "git"},
  >  {"path": ".twin", "ssh_url": "$ROOT/origins/one", "vcs": "git"}]
  > EOF
  $ herd clone | sort
  2 cloned, 0 already checked out, 0 blocked, 0 failed
  Clone complete: $ROOT/home/.twin
  Clone complete: $ROOT/home/twin
  $ ls -A | grep herd-clone || echo none
  none

A VCS that succeeds and leaves no clone has failed.

  $ rm -rf twin .twin
  $ cat >"$ROOT/bin/git" <<'EOF'
  > #!/bin/sh
  > exit 0
  > EOF
  $ chmod +x "$ROOT/bin/git"
  $ herd clone -j 1 -C twin 2>&1 | sed 's/: .*//' | head -1
  \xe2\x9c\x97 $ROOT/home/twin (exit 1) (esc)
