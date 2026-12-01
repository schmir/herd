How herd reads its own arguments, at the edges.

  $ . "$TESTDIR/setup.sh"
  $ cd "$HOME"

The version is asked for by -V or --version, or a run of V in a cluster. A
cluster with anything else in it, or a name that only starts like --version,
is a mistake, and after -- there are no options.

  $ herd -VV | grep -c '^herd '
  1
  $ herd -V -V | grep -c '^herd '
  1
  $ herd -hV | head -1 | cut -c1-12
  usage: herd 
  $ herd -Vx | head -1
  usage error: unknown flag -Vx
  $ herd --versions | head -1
  usage error: unknown option versions
  $ herd -- --version
  Unknown command "--version"
  [1]
  $ herd - | head -1 | cut -c1-12
  usage: herd 

What an option takes as its value is not read as an option.

  $ herd list -C -a
  No repository lists in $ROOT/home/.config/herd
  $ herd list -f -a
  "-a" is neither a configured filter nor a command; configured filters are "clean", "dirty", "field", "path", "sample", "url", "vcs"
  [1]
