# herd

`herd` manages a collection of Git repositories, checked out with
[Jujutsu](https://jj-vcs.github.io/jj/latest/) or with Git. It can clone
repositories, fetch and update them, and run arbitrary commands in selected
repositories.

## Install

With [uv](https://docs.astral.sh/uv/), on Linux or macOS:

```sh
uv tool install herd-cli
```

The command is `herd`. The PyPI name `herd` belongs to another project.

Binaries for Linux, macOS, OpenBSD and FreeBSD (ARM64 and x86-64) are on the
[releases page](https://github.com/schmir/herd/releases/latest). The OpenBSD
and FreeBSD binaries are built like the others, but CI cannot run them, so
they are untested. Unpack the archive for your platform. It unpacks into a
directory with the name of the archive, such as `herd-v0.6.0-linux-x86_64`;
put the `herd` in it on your `PATH`. Run `herd self-update` later to replace
that binary with the latest release.

`herd` is not signed with an Apple Developer ID, so if macOS refuses to run
a binary that was unpacked by Safari or Finder, clear the quarantine mark:

```sh
xattr -d com.apple.quarantine ~/.local/bin/herd
```

`herd --version` reports which release a binary is. Cloning and fetching
also require the VCS you use, `jj` or `git`, on `PATH`.

To build from source, see [README-dev.md](README-dev.md).

## Configure

`herd` reads its configuration from `$XDG_CONFIG_HOME/herd`, or from
`~/.config/herd` when `XDG_CONFIG_HOME` is not set.

`HERD_CONFIG` names another configuration instead. When it names a
directory, that directory is read in place of the default one. When it names
a file, that file is read in place of `config.edn`, and the repository lists
are read from the directory holding it, so `HERD_CONFIG=~/work/herd.edn`
keeps a configuration of its own beside the lists in `~/work`. A
`HERD_CONFIG` that names nothing is an error.

`-c PATH` or `--config PATH`, given before the command as in
`herd -c ~/work/herd.edn list`, names a configuration the same way for one
invocation, in place of `HERD_CONFIG`. A command `herd run` starts sees the
configuration in use as an absolute `HERD_CONFIG`, whether it was named by
`-c`, by a relative `HERD_CONFIG`, or is the default directory, so a `herd`
it runs in turn reads the same configuration.

### Repositories

Every `*.json` file in the configuration directory holds an array of
repositories:

```json
[
  {
    "path": "src/acme/api",
    "clone_url": "git@github.com:acme/api.git"
  },
  {
    "path": "src/acme/web",
    "clone_url": "git@github.com:acme/web.git",
    "vcs": "git"
  }
]
```

Both `path` and `clone_url`, the URL the repository is cloned from, are
required and must be strings. Older lists spell the URL `ssh_url`, which is
still read. An entry may carry both: then `clone_url` is used, unless it is
empty or null. The optional `vcs` is `"jj"` or `"git"` and decides how
`herd clone` checks that repository out; see
[Repository options](#repository-options). A few repositories can also be
written [inline](#inline-lists) in `config.edn` instead of in a file.

Every repository list is checked out under one or more **anchors**: the
directories its relative paths resolve against. By default there is a single
anchor, `$HOME`; herd exits with an error if `HOME` is not set. A path in a
list is relative to its anchor, and herd refuses an absolute one. The
anchors also decide which repositories a command considers; see
[Selection](#selection).

You can split repositories across any number of JSON files; files are loaded
in name order. Duplicate paths are accepted only when their URLs and their
repository options agree.

A repository list contains only repositories, so a script that generates one
does not need to know how herd is configured. The `:checkouts` rows in
`config.edn` configure where the list is anchored and how its repositories
are checked out.

### Settings

An optional `config.edn` in the configuration directory carries the
settings. A `config.clj` beside it can define filters and change the
settings (see [filters](#filters)):

```clojure
{:jobs 6

 :pager "less -FXR"

 :shell ["sh" "-c"]

 :checkout-defaults {:anchor "src" :vcs "jj"}

 :checkouts
 [{:list "work.json"   :anchor "work"}
  {:list "work.json"   :anchor "/srv/review" :vcs "git"}
  {:list "vendor.json" :anchor "/opt/vendor"
   :strip-components 1 :vcs "git"}
  {:list [{:path "dotfiles" :clone-url "git@github.com:me/dotfiles.git"}]
   :anchor "personal"}]

 :filters
 {"active" {:clj (fn [entry] (not (entry "archived")))}}

 :commands
 {"update" {:command "jj git fetch && jj up"
            :description "Fetch and update each repository."}}}
```

`:jobs` is the default number of operations run in parallel. `:pager` is the
command, run by the shell, that trees and the results of commands that ask
for it are shown through on a terminal; it defaults to `less -FXR` and
`false` turns the pager off. `:shell` is the shell that the pager, custom
commands and shell filters run in, written as the argument vector a command
follows, like `["bash" "-c"]` or `["zsh" "-o" "pipefail" "-c"]`; it defaults
to `["sh" "-c"]`. Its program is the command's `$0`. `:filters` names the
Clojure functions and shell commands that [select repositories](#filters).
Any other key at the top level is an error, so a misspelt setting is not
silently ignored.

`:checkouts` is where the repository lists are anchored. Each row takes one
repository list, either named by `:list` as it is named in the configuration
directory or written [inline](#inline-lists) as an array in `:list`, and
anchors its repositories at one directory. `:checkout-defaults` holds what
every row starts from, so a row naming one setting keeps the rest, and a
list no row reads is checked out once from `:checkout-defaults` alone —
dropping a list into the configuration directory checks it out rather than
waiting to be mentioned. That holds while no `:checkouts` are written, or
when `:checkout-defaults` sets an `:anchor` itself. Once rows exist and the
defaults name no anchor, a list no row reads is ignored, so that a list
renamed or misspelt in its row is not placed in `$HOME` by default;
`herd tree` lists such a list as ignored.

Without `:checkouts`, the anchor in `:checkout-defaults` is `$HOME` unless
you say otherwise. Setting it to `false` removes the default: a list in the
configuration directory that no anchored row reads then makes herd exit with
an error, as it does when `HOME` is not set.

A row whose `:list` names a file that is not in the configuration directory
is an error rather than a row quietly ignored: a row left behind by a
renamed or deleted list would otherwise stop applying without a word, and
the list it was written for would fall back to `:checkout-defaults`.

### Inline lists

A row's `:list` may hold its repositories itself, as an array, instead of
naming a file. That suits a few repositories that are not worth a file of
their own:

```clojure
{:checkouts
 [{:list [{:path "dotfiles" :clone-url "git@github.com:me/dotfiles.git"}
          {:path "notes" :clone-url "git@github.com:me/notes.git" :vcs "git"}]
   :anchor "personal"}]}
```

Entries take the keys of a JSON list's entries, spelled as the other
settings are: `:path`, `:clone-url`, `:vcs` and any other, such as `:group`,
that a filter reads. Filters see the list as the JSON a file would hold, so
a filter written for one works on the other, reading `clone_url`. Such a
list belongs to its row alone and is not shared by name with other rows.

### Anchors

A row's `:anchor` is the directory the relative paths in its configuration
file resolve against. A relative anchor resolves from `$HOME`, so the first
row above anchors `work.json` at `$HOME/work` and an entry such as
`team/api` resolves to `$HOME/work/team/api`. An absolute anchor is used
exactly as written and need not exist yet. A row that names no anchor at all
falls back to `:checkout-defaults`, and without those to `$HOME`.

Several rows reading the same file describe the same set of repositories
checked out under each of their anchors. `team/api` above names both
`$HOME/work/team/api` and `/srv/review/team/api`, and `herd clone` checks
the repository out at each. A path in a list is relative to the anchor: it
may be neither absolute nor contain a `..` component, so every repository
lies beneath the anchor of the row that places it. Once anchored, no
repository may lie inside another one; herd exits with an error naming both.

A row's `:strip-components` removes that many leading components from every
repository path before resolving it against the anchor. For example,
`vendor/acme/lib` with `:strip-components 1` becomes `acme/lib`. The value
is valid only on a `:checkouts` row and must be a non-negative integer. Zero
keeps the path unchanged. Removing the complete path, or more components
than it contains, is an error.

`:strip-components` may instead be a path ending in `/`. A repository whose
path does not start with that string is ignored by the row; for the others
the string is removed from the front. `"vendor/"` turns `vendor/acme/lib`
into `acme/lib` and ignores `other/lib`.

A repository list may itself be a symlink. It is still anchored by its
visible location in the configuration directory, which is also the name
`:list` knows it by, so point its rows at the directory tree it describes
when the list lives next to that tree.

### Repository options

`:vcs` decides how `herd clone` checks a repository out: `"jj"` for a
colocated Git/Jujutsu working copy, `"git"` for a plain Git one. It can be
set at three levels, and the innermost one that names it wins:

| Level          | Where it is written                |
| -------------- | ---------------------------------- |
| the repository | `"vcs"` on an entry in a JSON list |
| the checkout   | `:vcs` on a `:checkouts` row       |
| every checkout | `:vcs` in `:checkout-defaults`     |

A repository no level settles is checked out with `git`.

The row is where a location, rather than a repository, decides. With the
settings above, one `team/api` entry in `work.json` becomes a jj working
copy at `$HOME/work/team/api` and a plain Git one at `/srv/review/team/api`,
while an entry naming `"vcs": "git"` itself is a Git checkout under either
anchor.

### Filters

A repository list is often generated by something that knows far more about
each repository than `herd` needs. Those extra fields are kept as they are,
and a **filter** selects repositories by them. A filter is a Clojure
function. `herd` calls it with each entry of a list, as decoded JSON with
string keys, and keeps the entry when the function answers with anything but
`nil` or `false`.

Filters are named in `:filters`, and everything else refers to them by name:

```clojure
{:filters
 {"active"   {:clj (fn [entry] (not (entry "archived")))}
  "platform" {:clj (fn [entry] (= (entry "group") "platform"))}
  "reviewed" {:clj (fn [entry] (> (get entry "approvals" 0) 0))}}

 :checkouts
 [{:list "repos.json" :anchor "src"     :use-filters ["active" "reviewed"]}
  {:list "repos.json" :anchor "archive" :use-filters []}]}
```

`{:clj FORM}` holds a Clojure form that evaluates to the function. The form
is data in `config.edn`, as it is anywhere in Clojure, so it needs no quotes
and an editor can match its parentheses. Write several definitions as
`(do (def limit 3) (fn [entry] ...))`, or put them in `config.clj`. The form
is compiled in a file of its own, so it has the core library but not the
bindings of herd, and an error that the function raises fails the filter. A
string is not a filter: write the form itself. A name nothing defines is an
error rather than a selection that quietly matches nothing.

A `config.clj` in the configuration directory, beside `config.edn` if there
is one, is Clojure code. It can define filters without an entry in
`:filters`, with `define-filter`:

```clojure
(define-filter platform
  "In the platform group."
  [entry]
  (= (entry "group") "platform"))

(define-filter reviewed [entry]
  (> (get entry "approvals" 0) 0))
```

The form is `(define-filter NAME [DOCSTRING] PARAMS BODY...)`. `herd` finds
the filters by running the file, so top-level code in it runs on every
command. The first line of the docstring is the `:doc` of the filter (see
below). The file can hold other definitions that the filters use. A name
defined both there and in `:filters` is an error.

A list filter can take arguments. Write them after a colon, as for a
checkout filter: `-f group:platform` calls the function with the entry and
then the string `"platform"`, as in
`(define-filter group [entry name] (= (entry "group") name))`. A function
that does not take that many arguments is an error. `:use-filters` takes
them too: `"group:platform"`, or `"!group:platform"` to exclude.

A `:checkouts` row takes its filters in `:use-filters`, always as an array,
and they run as a pipeline: the first is applied to the list, the second to
what the first kept, and so on. The order makes no difference to the result
— `["active" "reviewed"]` selects the repositories that are both. A row
replaces the `:checkout-defaults` filters rather than adding to them, as it
does for `:vcs` and `:anchor`, so `:use-filters []` is how a row keeps
everything when `:checkout-defaults` filters.

A name written as `"!name"` keeps what the filter leaves out, as `-x` does
on the command line (see below). For this reason, a filter name cannot start
with `!`.

```clojure
{:checkouts [{:list "repos.json" :anchor "src"     :use-filters ["!archived"]}
             {:list "repos.json" :anchor "archive" :use-filters ["archived"]}]}
```

Because a row filters the list before anchoring it, two rows can take
different parts of one file, and only the entries a filter kept are read as
repositories — a list may carry entries that are not repositories at all.

Filters narrow what `herd` knows about rather than what one command does, so
`clone` checks out only what is left, and `list`, `fetch`, `run` and custom
commands all see the same repositories. On the command line, `-f` (or
`--filter`) names a filter to apply on top of whatever the rows already
filter, and repeating it narrows further:

```sh
herd list --filter active
herd clone -f active -f reviewed
herd run --filter platform -- jj st
```

`-x` (or `--exclude`) takes the same names and keeps what the filter leaves
out instead:

```sh
herd list -x active
herd run -f platform -x reviewed -- jj st
```

`-f` and `-x` apply in the order they are given, as one pipeline. `-x A`
keeps each entry of what it gets that `A` rejects.

A filter named this way is applied to **every** configured list, while a
row's `:use-filters` applies only to its own `:list`. Lists rarely have the
same shape — that is why filters exist — and a field a list does not carry
reads as `nil`. A function meant for `-f` has to expect that:
`(string/starts-with? (entry "group") "platform/")` raises an error on a
list with no `group`, and
`(string/starts-with? (or (entry "group") "") "platform/")` does not.

#### Shell filters

A filter can also ask the checkout itself. Say what a filter is by writing
it as a map: `{:clj form}` for a Clojure function, `{:sh command}` for a
shell command.

```clojure
{:filters
 {"repoactive"   {:clj (fn [entry] (some (fn [schedule] (string/starts-with? (schedule "name") "repoactive-")) (or (entry "schedules") [])))}
  "has-makefile" {:sh "test -f Makefile"}}}
```

A map can also hold `:doc`, one line that says what the filter is for. Shell
completion shows it next to the filter name, in place of the form or
command. The help of a command that takes `-f`, such as `herd list --help`,
lists the filters with it:

```clojure
{:filters
 {"has-makefile" {:sh "test -f Makefile" :doc "Has a Makefile."}}}
```

`-f` takes either kind by name, so it does not matter which a filter is. A
value that no filter is called is run as a shell command of its own, which
is how to try one before naming it:

```sh
herd run -f has-makefile make test
herd list -f platform -f 'git branch --show-current | grep -qx main'
herd list -x has-makefile
```

With `-x`, a command keeps the repositories where it exits with a status
other than 0. Status 126 and 127 are still a mistake, and a repository that
is not checked out is still dropped. For a command given in place of a name,
`-x 'cmd'` does the same as `-f '! cmd'`.

A shell filter can hold a command for each VCS, as a custom command does
with `:command-git` and `:command-jj`: write `:sh-git`, `:sh-jj` or both in
place of `:sh`. A repository whose VCS has no command does not pass the
filter, as one that is not checked out does not.

```clojure
{:filters
 {"ahead"
  {:sh-git `test "$(git rev-list --count '@{u}..HEAD')" -gt 0`
   :sh-jj `test -n "$(jj log --no-graph -T true -r '(::@ ~ ::remote_bookmarks()) ~ empty()')"`
   :doc "Has commits that no remote has."}}}
```

A checkout filter that is a shell command (`:sh`) named in `:filters` takes
arguments after a colon: `-f me-active:1w` or `-f 'me-active:1w 5w'`. After
a single colon, spaces separate the arguments. After a longer run of colons,
that run does: `me-active:::foo bar:::baz` gives `foo bar` and `baz`. The
arguments become `$1`, `$2` and so on in the command. A filter that is a
Clojure function gets them as its arguments after the entry.

A command runs through `sh -c` with the repository as its working directory,
nothing on its input and its output discarded, and keeps the repository when
it exits 0. It finds the repository described in the same `HERD_*` variables
as a [custom command](#custom-commands), with `HERD_COLOR` always `never`
since nobody sees what it prints. It cannot run where nothing is checked
out, so a repository that is not checked out is dropped. Status 126 and 127
mean the shell could not run the command, which is reported as a mistake
rather than as a repository that does not match. A single word that is
neither a filter nor a program on `PATH` is reported before anything is
read, with the filters there are, since it is most likely a filter name with
a typo in it.

Commands run after the selection, so the list filters among the `-f` values
narrow the lists first, in the order written, and the commands then narrow
what is left, along with the built-in `dirty` and `clean`. For the same
reason only the command line can use one: a `:use-filters` in a row or in
`:checkout-defaults` naming a checkout filter is an error, and so is
`clone -f` with a command, as clone is what makes the checkouts a command
would run in. `list` applies them to the configured repositories only, and
leaves the extra ones it finds on disk alone.

### Custom commands

Each entry in `:commands` becomes a subcommand with the same options as
`herd run`, listed in `herd --help` by its `:description`:

```clojure
{:commands
 {"update" {:command "jj git fetch && jj up"
            :description "Fetch and update each repository."}
  "status" {:command-git "git status --short"
            :command-jj "jj st"
            :description "Show the working-copy status."
            :show-output "always"}}}
```

A command is either a single `:command` string, or `:command-git` and
`:command-jj` strings chosen by what the repository actually contains — a
`.jj` directory selects the jj command, a `.git` directory the Git one. A
repository whose VCS has no command is skipped. Commands run through
`sh -c`, or the [`:shell`](#settings) configured, so pipes and `&&` work.
Arguments after `--` are not herd's: they are handed to the shell as they
are, as its positional parameters, and a command that wants them says where,
with `"$@"` or `$1`. A command finds the repository it runs in described in
its environment: `HERD_REPO_ANCHOR` is the [anchor](#anchors) it lies
beneath, `HERD_REPO_PATH` its path there as the repository list gives it
after `:strip-components`, `HERD_REPO_URL` the URL it is cloned from and
`HERD_REPO_VCS` `git` or `jj`. `HERD_AT_PATH` is where the repositories were
selected from, `-C` or the working directory, and `HERD_REPO_RELPATH` the
repository's path relative to it: `.` for the repository at that location
and `..` or further up for one containing it. Both have their symlinks
resolved, as selection compares them. `HERD_COLOR` is `always` when herd
prints in color and `never` when it does not, so a command can color what
herd captures the way herd colors its own output. The built-in `diff` is
`git diff --color="$HERD_COLOR" HEAD "$@"` and
`jj diff --color="$HERD_COLOR" "$@"`, so `herd diff -- --stat` shows the
stat, and the built-in `fetch` colors what `jj git fetch` prints the same
way. `:show-output` sets that command's default output condition, and
`:pager true` shows its results through the [pager](#settings) once the run
is over, as the built-in `diff` does; see [Use](#use). Custom names cannot
shadow the built-in commands `clone`, `completions`, `list`, `run`,
`self-update` and `tree`. `diff` and `fetch` are themselves custom commands
herd defines by default, so an entry of the same name in `:commands`
replaces them.

## Shell completions

`herd completions bash`, `zsh` or `fish` prints a completion script. The
scripts ask `herd` for its commands each time, so the ones defined in
`:commands` are completed too. After `-f`, `--filter`, `-x` or `--exclude`
they offer the names in `:filters` the same way.

Either load the script when the shell starts, which runs `herd` once per
shell, or write it to a file once.

```sh
# bash: in ~/.bashrc
source <(herd completions bash)

# zsh: in ~/.zshrc, after compinit
source <(herd completions zsh)

# fish: in ~/.config/fish/config.fish
herd completions fish | source
```

To use a file instead, write it where the shell looks for completions:

```sh
herd completions bash > ~/.local/share/bash-completion/completions/herd
herd completions zsh > ~/.zfunc/_herd    # with ~/.zfunc in $fpath
herd completions fish > ~/.config/fish/completions/herd.fish
```

## Use

List the selected repositories, one per line, as a status, path and URL
separated by tabs:

```sh
herd list
```

Every configured repository is listed whether or not it is checked out, each
line holding its status, path and URL separated by tabs, so the output is a
stable input for scripts (`cut -f2,3` gives path and URL):

```
ok	/home/you/src/acme/api	git@github.com:acme/api.git
missing	/home/you/src/acme/web	git@github.com:acme/web.git
blocked	/home/you/src/acme/docs	git@github.com:acme/docs.git
```

Compare the configuration with what is on disk by picking what to print with
`--not-ok` and `--extra`:

```sh
herd list --not-ok --extra
```

```
missing	/home/you/src/acme/web	git@github.com:acme/web.git
blocked	/home/you/src/acme/docs	git@github.com:acme/docs.git
extra	/home/you/src/scratch	git@github.com:you/scratch.git
```

`missing` means nothing, or an empty directory, is at the configured path,
and `blocked` means something else stands there, which `clone` leaves alone.
`extra` lists the Git and Jujutsu repositories found by discovery from the
location that no repository list defines, whatever their anchor; their URL
is the `origin` remote, empty when there is none. A repository a `-f` filter
leaves out is still configured, but one a checkout row's own `:use-filters`
leaves out is reported as `extra`, since it is not meant to be there.

`--ok`, `--not-ok` and `--extra` pick what to print instead: the configured
repositories that are on disk, the ones that are not ok (`missing` or
`blocked`, the ones worth a look), and the `extra` ones.
`herd list --ok --not-ok --extra` prints them all. Discovery starts at the
repository containing the location, or the location itself; it does not
enter repositories or hidden directories, and does not follow symbolic
links. `--max-depth N`, `--hidden` and `--follow-links` change that.

`--tree` draws what would be printed as a tree, from the directory that
holds the selected repositories, instead of as lines, and in color and
through `less` as `herd tree` is, unless `-P` (`--no-pager`) says otherwise.
Each repository is marked with its status. URLs are not drawn.

Clone missing repositories, as colocated Git/Jujutsu working copies or as
plain Git ones, following the repository options in force for each:

```sh
herd clone
```

A target holding a Git or Jujutsu repository is already checked out, and an
empty directory is cloned into. Anything else at the target blocks the
clone: `clone` names it and leaves it unchanged, since it cannot tell what
is there. `herd list` reports such a path as `blocked`. `clone` reports its
results as `herd run` does, and takes the same `--show-output`: by default a
clone that worked is named on one line, and each one that failed or was
blocked is shown as a block of its own. `always` shows what a clone that
worked printed in place of that line, and `never` shows neither. `clone`
finishes with a summary and exits non-zero if any clone failed or was
blocked:

```
Clone complete: /home/you/src/acme/web

✗ /home/you/src/acme/api (exit 128)
! Cloning into '/home/you/src/acme/.herd-clone-api'...
! git@github.com: Permission denied (publickey).
! fatal: Could not read from remote repository.
1 cloned, 1 already checked out, 0 blocked, 1 failed
```

A clone cannot ask you anything, so one that would have to fails instead. A
host ssh does not know yet fails with `Host key verification failed`, until
you connect to it once by hand, and a key with a passphrase needs an agent
holding it. To answer through a program of your own, set `SSH_ASKPASS`,
which `herd` then leaves in place. This relies on OpenSSH 8.4 or later. An
older ssh ignores it, but it cannot ask on the terminal either, since `herd`
runs it without one, so it fails like the others.

Fetch the Git remotes of every checked-out repository:

```sh
herd fetch
```

Show the uncommitted changes of every checked-out repository:

```sh
herd diff
```

Run any command in every checked-out repository:

```sh
herd run jj st
herd run --show-output always git remote -v
```

The command runs with the repository as its working directory.
`--show-output` takes `never`, `on-failure`, `on-success`, or `always`, and
defaults to `on-failure`: a successful command stays quiet, a failing one
shows what it printed. `on-success` does the opposite: it shows what each
successful command printed and hides the failures, which the summary still
counts. A command that printed nothing is reported only when it failed, so
`always` across a hundred repositories names just the ones that spoke up.
Output is captured per repository and reported as one block, so parallel
runs stay readable. Lines the command wrote to stdout follow `|`, those it
wrote to stderr follow `!`:

```
✓ /home/you/src/acme/api
| origin	git@github.com:acme/api.git (fetch)
| origin	git@github.com:acme/api.git (push)
```

On a terminal, `--pager` holds the results back until the run is over and
then shows them through the [pager](#settings), so a pager and the progress
display never draw over each other. `herd run` prints them as they arrive
unless asked, `herd diff` pages them unless `--no-pager` says otherwise, and
a [custom command](#custom-commands) pages them when it sets `:pager`.

A failed command is headed by `✗` and its exit status. On a terminal the
heading is green when the command succeeded and red when it failed, a dimmed
rule runs through it to the edge of the screen with the exit status near its
end, and the `|` and `!` in front of the output are dimmed, unless
`NO_COLOR` is set.

Commands do not receive terminal input, so they must be non-interactive.
Each runs in a session of its own, with no terminal to open, so a program
that tries to ask on the terminal, as `sudo` does, fails at once rather than
waiting behind the progress display. Git and ssh are told to fail rather
than ask, as they are for a clone. `run`, `fetch`, and custom commands
finish with a summary and exit non-zero if any command failed:

```
3 succeeded, 0 failed, 0 skipped, 1 not checked out
```

On a terminal the progress block shows each repository's running time in
front of its path once it has run for more than five seconds.

Repositories that are not checked out are skipped rather than counted as
failures, so `herd run` is safe to use before everything has been cloned. A
blocked path holds no repository, so it counts as not checked out too.

The results are what the commands produced, so they go to stdout, while the
progress and the summary go to stderr; `clone` reports each repository and
its summary the same way. `herd diff | less` pages the diffs,
`herd run … > out` keeps the results, and `2>/dev/null` leaves only them.

`clone`, `fetch`, `run`, and custom commands take `-j N` (or `--jobs N`) to
override how many repositories are worked on at the same time:

```sh
herd clone -j 12
```

`run`, `fetch`, and custom commands take `-n N` (or `--limit N`) to stop
once the command has run in N repositories. Repositories that are skipped or
not checked out do not count:

```sh
herd run -n 3 git pull
```

`run`, `list`, and custom commands take `--sample PERCENT` to select only
about that share of the repositories. A repository is picked when the CRC-32
of its clone URL falls in the first PERCENT percent of the checksum's range,
so every machine picks the same repositories, and a smaller sample is part
of every larger one. `herd list --sample 10` shows what
`herd run --sample 10` acts on:

```sh
herd list --sample 10
herd run --sample 10 git pull
```

`--sample LOW:HIGH` picks the half-open range from LOW up to, but not
including, HIGH percent, as a slice does. A missing LOW is 0 and a missing
HIGH is 100, so `--sample 10` is short for `--sample :10`. Percentages are
whole numbers. Ranges that meet share no repository, so a change can be
rolled out in steps:

```sh
herd run --sample :10 git pull
herd run --sample 10:50 git pull
herd run --sample 50: git pull
```

`--sample` is short for the built-in filter `sample`: `--sample 10:50` is
`-f sample:10:50`. As a filter it also works with `clone` and in
`:use-filters`, and `-x sample:10` keeps the repositories the sample leaves
out.

### Tree

`herd tree` draws the filesystem the configuration describes: the
directories its lists are anchored at, each marked with the lists and
`:checkouts` rows placed there and their options, and the repositories
checked out beneath them.

```sh
herd tree
```

A directory gives the number of repositories directly in it; `-r`
(`--repositories`) also lists them. On a terminal, repositories are printed
in green and the notes on a directory dimmed, unless `NO_COLOR` is set, and
the tree is shown through the `:pager`, by default `less -FXR`, which prints
a short tree and lets you scroll a long one. `-P` (`--no-pager`) prints it
directly instead.

## Selection

Commands act on the repositories selected from the current directory.
Selection has two parts, and both must hold. A [filter](#filters) narrows
the result further.

By path, a repository is selected when it is at or below the current
directory, or when it contains the current directory. Standing anywhere
inside a working copy therefore selects that repository, however deep.

By anchor, only repositories reached from an anchor that contains the
current directory take part. This keeps a command run from a broad parent
such as `/` from reaching unrelated groups of repositories. Given:

```
~/.config/herd/personal.json          anchored at ~
~/.config/herd/work.json              anchored at ~/work
~/.config/herd/config.edn             {:checkouts [{:list "work.json" :anchor "work"}]}
```

running `herd list` in `~` selects only the repositories from
`personal.json`, because `~/work` does not contain `~`. Running it in
`~/work/team/api` selects from both files, because `~` and `~/work` both
contain that directory.

All commands accept `-C PATH` (or `--at PATH`) to select as if invoked
somewhere else:

```sh
herd list -C "$HOME/src/acme"
herd run -C "$HOME/src/acme/api" jj log -r @
```

Use `-a` or `--all-anchors` to consider every repository list regardless of
its anchor. To operate on all configured repositories, combine it with the
filesystem root:

```sh
herd list --all-anchors -C /
herd clone --all-anchors -C /
```

Use `-f NAME` (or `--filter NAME`) to keep only the repositories a
[named filter](#filters) selects, whatever their location. Repeating it
feeds each filter what the one before it answered with, on top of whatever
the rows already filtered:

```sh
herd list -a -C / --filter active
herd clone -a -C / -f active -f reviewed
```

Use `-x NAME` (or `--exclude NAME`) to leave out the repositories that a
named filter selects. It mixes with `-f` in the order given.

`--dirty` and `--clean` narrow the selection by what is in each working
copy, for `list`, `run`, `fetch`, `diff` and custom commands. A Git
repository is dirty when `git status --porcelain` prints anything, so
untracked files count; a jj repository is dirty when its working-copy commit
is not empty. A repository that is not checked out is neither, and asking
for both flags is a mistake. They apply on top of everything above, and
`list` leaves the extra repositories it finds on disk alone. They are short
for the built-in checkout filters `dirty` and `clean`, so `-f dirty` is
`--dirty`, and `-x dirty` is `--clean`. Like any checkout filter, they work
only on the command line:

```sh
herd run --dirty git status --short
herd list --clean
```

When nothing is selected, `herd` says whether a filter left nothing, no
anchor contained the location, or no repository was in range, and points at
`--all-anchors`. An empty selection is not an error.

Run `herd --help` or `herd <command> --help` for the complete command-line
reference, including any custom commands.

## Develop

See [README-dev.md](README-dev.md) for building, testing and the layout of
the sources.

## License

`herd` is licensed under [GPL-3.0-only](LICENSE).
