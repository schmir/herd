The command line itself: help, version, and the mistakes herd rejects.

  $ . "$TESTDIR/setup.sh"

--version answers without reading the configuration, so a broken one does
not stop it.

  $ echo '[' >"$CONFIG/broken.json"
  $ herd --version
  herd \S+ (re)

--licenses does too. The binary carries the notices, as herd self-update
installs nothing but the binary.

  $ (cd / && herd --licenses) | sed -n '1p;/^Third-party/p;/^Copyright (c) 2022 babashka/p'
  herd is licensed under the GNU General Public License, version 3 only
  Third-party notices for the herd binary
  Copyright (c) 2022 babashka
  $ rm "$CONFIG/broken.json"

--help shows how herd was invoked and lists the built-in commands.

  $ herd --help | head -1
  Usage: herd [options] COMMAND [ARGS]...
  $ herd --help | sed -n '/Commands:/,/^ *$/p'
  Commands:
    clone       Check out the configured repositories beneath a path.
    completions Print a shell completion script for herd.
    diff        Show working copy changes in configured repositories beneath a path.
    fetch       Fetch Git remotes in configured repositories beneath a path.
    list        Print the configured repositories beneath a path.
    run         Run a command in each configured repository beneath a path.
    self-update Replace this herd with the latest release.
    tree        Print the repositories as a tree of the filesystem.
  \s* (re)

Naming no command shows the same help, but fails.

  $ herd > /dev/null
  [1]

  $ herd bogus
  Unknown command "bogus"
  [1]

A flag takes no value but true or false, and only after =.

  $ herd --version=1
  usage error: Invalid value for option --version: cannot transform input "1" to boolean
  [1]
  $ herd list --all-anchors=yes
  usage error: Invalid value for option --all-anchors: cannot transform input "yes" to boolean
  [1]

An option another command has is unknown to list.

  $ herd list --jobs 2
  usage error: Unknown option: --jobs
  [1]

--jobs takes a positive integer.

  $ herd clone -j 0
  Invalid --jobs: expected a positive integer no greater than 2147483647
  [1]
  $ herd fetch --jobs many
  Invalid --jobs: expected a positive integer no greater than 2147483647
  [1]

--limit takes a positive integer too.

  $ herd run -n 0 true
  Invalid --limit: expected a positive integer no greater than 2147483647
  [1]
  $ herd fetch --limit some
  Invalid --limit: expected a positive integer no greater than 2147483647
  [1]

--show-output takes one of four conditions.

  $ herd run --show-output sometimes true
  Invalid --show-output: expected "never", "on-failure", "on-success", or "always"
  [1]

  $ herd run
  herd run needs a command
  [1]

--pager and --no-pager say opposite things.

  $ herd diff --pager --no-pager
  usage error: --pager and --no-pager exclude each other
  [1]

Nothing configured yet is not a failure.

  $ herd list
  No repository lists in $ROOT/home/.config/herd
  $ herd clone
  No repository lists in $ROOT/home/.config/herd
  $ herd run true
  No repository lists in $ROOT/home/.config/herd
  $ herd fetch
  No repository lists in $ROOT/home/.config/herd
  $ herd tree
  No repository lists in $ROOT/home/.config/herd

Discovering extra repositories needs no list, with a filter named or not.

  $ git init -q scratch
  $ cat >"$CONFIG/config.edn" <<'EOF'
  > {:filters {"a" {:clj (fn [e] (= (e "group") "a"))}}}
  > EOF
  $ herd list --extra
  extra\t$ROOT/scratch\t (esc)
  $ herd list --extra -f a
  extra\t$ROOT/scratch\t (esc)
  $ rm -rf scratch "$CONFIG/config.edn"

Nor is a configuration directory that does not exist yet.

  $ (export XDG_CONFIG_HOME="$ROOT/absent"; herd list)
  No repository lists in $ROOT/absent/herd
  $ (export XDG_CONFIG_HOME="$ROOT/absent"; herd clone)
  No repository lists in $ROOT/absent/herd
  $ (export XDG_CONFIG_HOME="$ROOT/absent"; herd run true)
  No repository lists in $ROOT/absent/herd
  $ (export XDG_CONFIG_HOME="$ROOT/absent"; herd fetch)
  No repository lists in $ROOT/absent/herd
  $ (export XDG_CONFIG_HOME="$ROOT/absent"; herd tree)
  No repository lists in $ROOT/absent/herd

Without HERD_CONFIG, XDG_CONFIG_HOME or HOME there is nowhere to look.

  $ env -u HOME -u XDG_CONFIG_HOME "$HERD" list
  None of HERD_CONFIG, XDG_CONFIG_HOME and HOME is set, so there is no configuration directory to read
  [1]

-V is the short form of --version.

  $ test "$(herd -V)" = "$(herd --version)"

Every command selects by location, anchor and filter, and those that work
on repositories document their defaults.

  $ for command in clone fetch list run; do
  >   COLUMNS=200 herd $command --help | grep -E -e '-(C|a|f|j|n), |--show-output' | sed 's/  */ /g'
  > done
   -C, --at PATH Select repositories using PATH as the working location. (default: the current directory)
   -a, --all-anchors Consider repositories from every configuration anchor.
   -f, --filter NAME Select only repositories kept by the named filter.
   --show-output WHEN Show command output: never, on-failure, on-success, or always. (default: on-failure)
   -j, --jobs N Run at most N repository operations at the same time. (default: 6)
   -C, --at PATH Select repositories using PATH as the working location. (default: the current directory)
   -a, --all-anchors Consider repositories from every configuration anchor.
   -f, --filter NAME Select only repositories kept by the named filter.
   --show-output WHEN Show command output: never, on-failure, on-success, or always. (default: on-failure)
   -j, --jobs N Run at most N repository operations at the same time. (default: 6)
   -n, --limit N Stop after the command has run in N repositories.
   -C, --at PATH Select repositories using PATH as the working location. (default: the current directory)
   -a, --all-anchors Consider repositories from every configuration anchor.
   -f, --filter NAME Select only repositories kept by the named filter.
   -C, --at PATH Select repositories using PATH as the working location. (default: the current directory)
   -a, --all-anchors Consider repositories from every configuration anchor.
   -f, --filter NAME Select only repositories kept by the named filter.
   --show-output WHEN Show command output: never, on-failure, on-success, or always. (default: on-failure)
   -j, --jobs N Run at most N repository operations at the same time. (default: 6)
   -n, --limit N Stop after the command has run in N repositories.

Asking for help in a cluster works when the rest of the cluster is
valid. A mistake anywhere wins over the help. In -xh and -jh the h is the
value of the option.

  $ for args in "list -h" "list -ah" "list -ha" "-h"; do
  >   herd $args > /dev/null && echo "$args: help"
  > done
  list -h: help
  list -ah: help
  list -ha: help
  -h: help
  $ for args in "list -hx" "list -h --bogus" \
  >             "-x list -h" "--version=" "--help=x" "list -C / --help=x"; do
  >   herd $args | grep -q 'usage error' && echo "$args: usage error"
  > done
  list -hx: usage error
  list -h --bogus: usage error
  -x list -h: usage error
  --version=: usage error
  --help=x: usage error
  list -C / --help=x: usage error

A flag is only looked for where options are read: the command run passes
on is left alone. An option is not the value of the option before it.

  $ herd list --at --all-anchors
  usage error: Missing value for option --at
  [1]
  $ herd run true --help=x | tail -1
  No repository lists in $ROOT/home/.config/herd
  $ herd run -j 1 -- true --version=x | tail -1
  No repository lists in $ROOT/home/.config/herd

Every --jobs that is not a positive integer in range is refused.

  $ for jobs in -2 1.5 2147483648 1e18; do herd run --jobs $jobs true; done
  Invalid --jobs: expected a positive integer no greater than 2147483647
  Invalid --jobs: expected a positive integer no greater than 2147483647
  Invalid --jobs: expected a positive integer no greater than 2147483647
  Invalid --jobs: expected a positive integer no greater than 2147483647
  [1]

Naming a repository list on the command line is not how herd is told
about one.

  $ echo '[]' > extra.json
  $ herd list --at . extra.json
  usage error: Unexpected argument: extra.json
  [1]

A custom command is listed in --help with its description, and its own
help shows its configured output default. A configured :jobs becomes the
documented default, whatever the command line asks for.

  $ cat >"$CONFIG/config.edn" <<'EOF'
  > {:jobs 2
  >  :commands {"mark" {:command "touch marker"
  >                     :description "Create a marker in each repository."
  >                     :show-output "always"}}}
  > EOF
  $ herd --help | grep '^  mark'
    mark        Create a marker in each repository.
  $ COLUMNS=200 herd mark --help | grep -E -e '-j, |--show-output' | sed 's/  */ /g'
   --show-output WHEN Show command output: never, on-failure, on-success, or always. (default: always)
   -j, --jobs N Run at most N repository operations at the same time. (default: 2)
  $ for command in clone fetch run; do
  >   COLUMNS=200 herd $command --help | grep -e --jobs | grep -o '(default: [0-9]*)'
  > done
  (default: 2)
  (default: 2)
  (default: 2)
  $ COLUMNS=200 herd run --jobs 5 --help | grep -e --jobs | grep -o '(default: [0-9]*)'
  (default: 2)

The help of a command that takes -f lists the configured filters, each
with its :doc. A filter without one shows its name only. Clone lists only
the filters it can use, and a command that takes no filter lists none.

  $ cat >"$CONFIG/config.edn" <<'EOF'
  > {:commands {"mark" {:command "touch marker"
  >                     :description "Create a marker in each repository."}}
  >  :filters {"tier1" {:clj (fn [e] (= (e "tier") 1)) :doc "Repositories of the first tier."}
  >            "active" {:clj (fn [e] (e "active"))}
  >            "has-readme" {:sh "test -f README.md" :doc "Has a README.md."}}}
  > EOF
  $ for command in list run mark; do herd $command --help | sed -n '/Filters:/,$p'; done
  Filters:
    active
    clean       Checkouts with no changes that nobody has committed
    dirty       Checkouts with changes that nobody has committed
    field       Repositories with a field that matches the glob: field:KEY=GLOB
    has-readme  Has a README.md.
    path        Repositories whose path matches the glob: path:team/*
    sample      A stable share by clone URL: sample:PERCENT or sample:LOW:HIGH
    tier1       Repositories of the first tier.
    url         Repositories with a clone URL that matches the glob: url:**github.com**
    vcs         Repositories that use the VCS NAME: vcs:git or vcs:jj
  Filters:
    active
    clean       Checkouts with no changes that nobody has committed
    dirty       Checkouts with changes that nobody has committed
    field       Repositories with a field that matches the glob: field:KEY=GLOB
    has-readme  Has a README.md.
    path        Repositories whose path matches the glob: path:team/*
    sample      A stable share by clone URL: sample:PERCENT or sample:LOW:HIGH
    tier1       Repositories of the first tier.
    url         Repositories with a clone URL that matches the glob: url:**github.com**
    vcs         Repositories that use the VCS NAME: vcs:git or vcs:jj
  Filters:
    active
    clean       Checkouts with no changes that nobody has committed
    dirty       Checkouts with changes that nobody has committed
    field       Repositories with a field that matches the glob: field:KEY=GLOB
    has-readme  Has a README.md.
    path        Repositories whose path matches the glob: path:team/*
    sample      A stable share by clone URL: sample:PERCENT or sample:LOW:HIGH
    tier1       Repositories of the first tier.
    url         Repositories with a clone URL that matches the glob: url:**github.com**
    vcs         Repositories that use the VCS NAME: vcs:git or vcs:jj
  $ herd clone --help | sed -n '/Filters:/,$p'
  Filters:
    active
    field   Repositories with a field that matches the glob: field:KEY=GLOB
    path    Repositories whose path matches the glob: path:team/*
    sample  A stable share by clone URL: sample:PERCENT or sample:LOW:HIGH
    tier1   Repositories of the first tier.
    url     Repositories with a clone URL that matches the glob: url:**github.com**
    vcs     Repositories that use the VCS NAME: vcs:git or vcs:jj
  $ herd tree --help | grep -c Filters:
  0
  [1]
  $ herd --help | grep -c Filters:
  0
  [1]

Without filters, the help has no such section.

  $ echo '{}' >"$CONFIG/config.edn"
  $ herd list --help | grep -c Filters:
  1
  $ cat >"$CONFIG/config.edn" <<'EOF'
  > {:jobs 2
  >  :commands {"mark" {:command "touch marker"
  >                     :description "Create a marker in each repository."
  >                     :show-output "always"}}}
  > EOF

A custom command with no list to work on says so, as the others do.

  $ herd mark
  No repository lists in $ROOT/home/.config/herd

The bare invocation prints exactly what --help prints.

  $ herd --help > help.txt
  $ herd > bare.txt
  [1]
  $ cmp help.txt bare.txt

-V works with a broken configuration, like --version.

  $ echo '{:checkouts' >"$CONFIG/config.edn"
  $ herd list > /dev/null
  [1]
  $ herd -V
  herd \S+ (re)

Only as the first argument does it answer. Anywhere else before the command,
herd refuses it, before the configuration is read.

  $ herd -c "$CONFIG" -V
  usage error: --version applies only as the first argument
  [1]
  $ echo '{}' >"$CONFIG/config.edn"
  $ herd -c "$CONFIG" -V
  usage error: --version applies only as the first argument
  [1]
  $ herd -c "$CONFIG" --licenses
  usage error: --licenses applies only as the first argument
  [1]
  $ echo '{:checkouts' >"$CONFIG/config.edn"

Only as the first argument does it answer before the configuration is read.

  $ herd list --version
  Configuration error: $ROOT/home/.config/herd/config.edn: ReadError: unexpected end of text at byte 12
  [1]

With no HERD_CONFIG, XDG_CONFIG_HOME or HOME, there is nowhere to look.

  $ env -u HOME -u XDG_CONFIG_HOME -u HERD_CONFIG "$HERD" list
  None of HERD_CONFIG, XDG_CONFIG_HOME and HOME is set, so there is no configuration directory to read
  [1]
