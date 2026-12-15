How herd reads its own arguments, at the edges.

  $ . "$TESTDIR/setup.sh"
  $ cd "$HOME"

The version is asked for by -V or --version, or a run of V in a cluster. A
cluster with anything else in it, or a name that only starts like --version,
is a mistake, and after -- there are no options. Help wins over -V.

  $ herd -VV | grep -c '^herd '
  1
  $ herd -V -V | grep -c '^herd '
  1
  $ herd -hV | head -1
  Usage: herd [options] COMMAND [ARGS]...
  $ herd -Vx
  usage error: Unknown option: -x
  [1]
  $ herd --versions
  usage error: Unknown option: --versions
  [1]
  $ herd -- --version
  Unknown command "--version"
  [1]
  $ herd -
  Unknown command "-"
  [1]

An option is not read as the value of the option before it.

  $ herd list -C -a
  usage error: Missing value for option -C
  [1]
  $ herd list -f -a
  usage error: Missing value for option -f
  [1]

A flag before the command of run does not take true or false as its value.

  $ herd run -a true
  No repository lists in $ROOT/home/.config/herd
