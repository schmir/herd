# herd reference

`herd` runs commands across repositories described by JSON repository lists.
It supports Git and jj checkouts, parallel execution, location-based
selection, list and checkout filters, cloning, status reports, and custom
commands.

## Command line

Top-level options:

```text
-c, --config PATH   Read this configuration directory or settings file.
-V, --version       Print the build version.
--licenses          Print the licenses of herd and of the code it contains.
-h, --help          Show help.
```

The built-in subcommands are:

### `herd clone`

Clone selected repositories that are not checked out. Existing repositories
are reported as `already checked out`; a non-empty path that is not a Git or
jj repository is `blocked`.

```text
herd clone [-C PATH] [-a] [-f NAME] [-x NAME] [--show-output WHEN] [-j N]
```

`--show-output` is `never`, `on-failure` (the default), `on-success`, or
`always`.

### `herd list`

Print selected repositories as tab-separated `status`, `path` and clone URL.
The status is `ok`, `missing`, `blocked`, or `extra`.

```text
herd list [-C PATH] [-a] [-f NAME] [-x NAME] [--sample PERCENT]
           [--dirty | --clean] [--ok] [--not-ok] [--extra]
           [-t, --tree] [-P, --no-pager]
           [--max-depth N] [--hidden] [--follow-links]
```

Without `--ok`, `--not-ok`, or `--extra`, `list` prints all configured
repositories. `--ok` and `--not-ok` pick those that are ok or not, and
`--extra` discovers Git and jj repositories from the selected path or its
innermost containing repository. It reports repositories that no configured
repository names.

`--tree` renders the selected paths as a filesystem tree. Discovery options
apply only when extra repositories are requested. `-P, --no-pager` is valid
only with `--tree`.

The statuses have these meanings:

| Status    | Meaning                                               |
| --------- | ----------------------------------------------------- |
| `ok`      | The path contains a Git or jj repository.             |
| `missing` | The path does not exist or is an empty directory.     |
| `blocked` | The path contains something that is not a repository. |
| `extra`   | Discovery found a repository that no list names.      |

### `herd run`

Run a command directly in each selected checked-out repository. herd does
not pass `herd run` through a shell, so shell syntax is not interpreted. For
example, `herd run 'pwd && pwd'` tries to find a program with that name and
fails; use `herd run sh -c 'pwd && pwd'` when shell syntax is needed.

Scripts run directly need a shebang that names their interpreter. A script
without one fails with command status 126. To run it, name its interpreter
explicitly, for example `herd run sh ./script` for a shell script.

```text
herd run [-C PATH] [-a] [-f NAME] [-x NAME] [--dirty | --clean]
         [--sample PERCENT] [--show-output WHEN]
         [-j N] [-n N] [-p, --pager | -P, --no-pager]
         CMD [CMD-ARGS...]
```

`-n, --limit N` limits the number of repositories in which the command
starts. Repositories without a command for their VCS and repositories
without a checkout do not consume the limit.

Command output is grouped per repository. `--show-output never` hides it;
`on-failure` shows output only for failures; `on-success` shows output only
for successes; `always` shows output for both successes and failures. A
pager is used only for colored terminal output.

### `herd tree`

Print the complete configured filesystem tree, regardless of the current
location:

```text
herd tree [-r, --repositories] [-P, --no-pager]
```

`--repositories` includes repository entries. The default tree shows the
configuration's placements and their anchors. A row whose list file is
missing is marked `broken: list file missing`, with no repositories; other
commands fail on it only when their working location is inside the
placement's anchor.

### `herd self-update`

Replace the running `herd` with the latest release, or with the release
`VERSION` names:

```text
herd self-update [VERSION]
```

`VERSION` is a release tag such as `v0.3.1`, or the same version without the
`v`, such as `0.3.1`. It can name an older release as well as a newer one.
Releases before the first one that has `herd self-update` cannot update
themselves again, so after installing one of them, download the next release
from the releases page instead.

`herd self-update` does not read the configuration, so a broken `config.edn`
cannot stop it. This holds when `self-update` is the first argument.

A `herd` installed with `uv tool install herd-cli` belongs to uv, so
`herd self-update` does not replace it. It runs
`uv tool install --force herd-cli@latest`, or
`uv tool install --force herd-cli==VERSION` when a `VERSION` is given, which
also lifts a pin left by an earlier `self-update VERSION`. `uv` must be on
`PATH`. The rest of this section describes a herd that uv did not install.

herd asks GitHub for the release. If its tag is the version `herd --version`
reports, nothing changes. Otherwise herd downloads the archive for this
platform and the release's `SHA256SUMS` file, and checks the archive against
its checksum. It then unpacks `herd` from the directory in the archive,
which has the name of the archive without `.tar.gz`, and runs the new binary
with `--version`. If that binary fails, for example because the system
cannot run it, or reports a different release, herd keeps the old binary.
Otherwise herd renames the new binary over the old one. When `herd` was
started through a symbolic link, the file the link points to is replaced and
the link stays. The download is staged in a hidden directory next to that
file, so herd must be able to write to that directory. A binary in a
read-only location, such as the Nix store, cannot update itself.

`HERD_RELEASES_URL` replaces
`https://api.github.com/repos/schmir/herd/releases` as the URL the releases
are described under. herd reads the latest release from `<URL>/latest` and a
named release from `<URL>/tags/<TAG>`, in the format of GitHub's
[releases API](https://docs.github.com/en/rest/releases/releases). herd
downloads each asset from the `browser_download_url` the description lists.
Only `https` and `file` URLs are accepted.

GitHub allows 60 API requests an hour from one address without a token, so
on a shared address the release lookup can fail with status 403 or 429. When
`GH_TOKEN` or else `GITHUB_TOKEN` holds a token, as `gh` reads them, herd
sends it with the release lookup to `https://api.github.com`, which raises
the limit. Any token works, even one granted no scopes. herd never sends it
to another host, to the asset downloads, or on curl's command line, where
other users of the machine could read it.

The command needs `curl`, `tar`, and one of `sha256sum`, `shasum` or
`sha256` (OpenBSD) on `PATH`. Any failure exits 1 and leaves the old binary
in place.

### `herd completions`

Print a completion script for one of the supported shells, or answer an
internal query from a completion script:

```text
herd completions bash|zsh|fish|commands|filters
```

`commands` and `filters` are internal subcommands. The generated completion
scripts call them to get the current subcommand and filter names. They are
not operations that run across repositories:

```text
herd completions commands   # print command names and descriptions
herd completions filters    # print filter names and what describes each
```

### `herd diff` and `herd fetch`

These are default custom commands. `diff` runs `git diff` or `jj diff` and
shows output through the pager. `fetch` runs `git fetch` or `jj git fetch`.
`fetch` uses `on-failure` output: successful output is hidden, and failed
output is captured and shown after the command completes. Both accept the
selection and run options used by `herd run`.

## Selection options

Every repository command selects by location. If the user does not pass `-C`
or `--at`, herd uses the current directory. It selects repositories at that
directory, below it, or containing it. This means that a command such as
`herd list` usually acts on the repositories related to the directory where
the user runs it, not on every configured repository.

The common selection options are:

```text
-C, --at PATH       Select relative to PATH (default: current directory).
-a, --all-anchors   Consider every configured anchor.
-f, --filter NAME   Apply a named filter or checkout command; repeatable.
-x, --exclude NAME  Keep what a named filter or checkout command leaves out;
                    repeatable.
```

`-C`, `-a`, `-f`, and `-x` apply to `clone`, `list`, `run`, and custom
commands. `--sample` and `--dirty`/`--clean` apply to `list`, `run`, and
custom commands, but not `clone`. `--jobs` applies to `clone`, `run`, and
custom commands, but not `list`.

`--sample` accepts whole percentages from 1 to 100, or ranges with
`0 <= LOW < HIGH <= 100`. Either range end may be empty, so `:50` means
`0:50` and `50:` means `50:100`. The CRC-32 of each clone URL determines
membership, so the same URL is selected consistently across machines.
`--dirty` and `--clean` cannot be combined. They are short for the built-in
checkout filters `dirty` and `clean`: `-f dirty` is `--dirty`, and
`-x dirty` is `--clean`. A repository that is not checked out is neither,
even with `-x`. Like any checkout filter, they take no arguments here, and
`clone` and `:use-filters` cannot use them.

Use `--sample` to run a command on a repeatable subset of the selected
repositories, for example to test a change on part of a large catalog.
`--sample SAMPLE` is the same as `-f sample:SAMPLE`, the built-in filter. A
colon starts the arguments of a filter, so `--sample 9:20` is
`-f sample:9:20`. As a filter, it also works for `clone` and in
`:use-filters`, and `-x sample:SAMPLE` keeps the rest.

`--at PATH` changes the selection location. By default, only anchors that
contain that location participate. `--all-anchors` removes the anchor
restriction but still applies the location relation.

## Configuration

The default configuration directory is `$XDG_CONFIG_HOME/herd`, or
`$HOME/.config/herd`. `HERD_CONFIG` can name either a configuration
directory or a settings file. `--config PATH` selects the same kinds of
paths for one invocation. When `PATH` is a settings file, herd reads the
repository lists from that file's directory. A settings file is named
`config.edn`; it uses EDN, the data notation of Clojure. It contains data
only, and herd does not run it as code. A Clojure file goes with it,
`config.clj`, the same name with `.clj` in place of `.edn`. herd reads both
when they are there, and either can be left out. A `PATH` that ends in
`.clj` names the settings file that goes with it.

Use `--version` or `-V` as the first argument to show the version before
herd reads the configuration. `--licenses` as the first argument works the
same way. Other commands read the configuration before they show help. An
invalid configuration can therefore make `--help` fail.

A missing configuration directory, or one that contains no repository lists,
is normal for `clone`, `run`, custom commands, and plain `list`: herd prints
a message and exits successfully. `list --extra` prints no such message and
continue with discovery. A path named by `HERD_CONFIG` or `--config` must
exist; a missing path is a configuration error.

The top-level settings are:

```clojure
{:jobs 6
 :pager "less -FXR"       ; false disables paging
 :shell ["sh" "-c"]
 :checkout-defaults {...}
 :checkouts [...]
 :filters {...}
 :commands {...}}
```

`:jobs` must be a positive integer. `:shell` is a non-empty vector of
non-empty strings. For a command string, herd runs the words of `:shell`,
then the command, then the first word of `:shell`, then the arguments. The
program name becomes `$0`, and command arguments start at `$1`. The default
is `["sh" "-c"]`.

### Repository lists and checkout rows

Every `*.json` file in the configuration directory is a repository list.
Each entry requires `path` and either `clone_url` or `ssh_url`:

```json
[
  { "path": "acme/api", "clone_url": "git@github.com:acme/api.git" },
  {
    "path": "acme/tools",
    "clone_url": "https://example.test/tools.git",
    "vcs": "jj"
  }
]
```

`vcs` is optional and is `git` by default. Valid values are `git` and `jj`.
Other entry fields are retained and may be used by filters. Entries are
validated after list filters run, so a filter can remove an entry that herd
could not use. A path is relative to the anchor: it must be neither absolute
nor contain a `..` component. An entry can contain both `clone_url` and
`ssh_url`; `clone_url` is used unless it is empty or null.

`:checkouts` says where lists are placed. A row can name a file or contain
an inline array of repository objects:

```clojure
{:checkout-defaults {:anchor "src"
                     :vcs "git"}
 :checkouts [{:list "projects.json"
              :anchor "work"
              :use-filters ["active"]
              :strip-components 1}
             {:list [{:path "local/tool"
                      :clone-url "https://example.test/tool.git"}]
              :anchor "/srv/repos"}]}
```

Rows inherit `:checkout-defaults`; row values override them. For `:vcs`, the
entry value has priority over the row value, and the row value has priority
over `:checkout-defaults`. A row's `:use-filters` replaces the default list;
use `[]` to clear the default filters. `:anchor` is resolved relative to
`$HOME` unless absolute. A leading `~` or `~/` also means `$HOME`, so
`~/src` and `src` are the same anchor. An anchor that starts with `~user` is
an error, because nothing expands it; start it with `./` for a directory of
that name. Nothing else, such as `$HOME`, is expanded. A list with no
checkout row uses the defaults alone. If no anchor is set at any level and
there are no `:checkouts` at all, this places the list directly under
`$HOME`. With `:checkouts` written and no anchor in `:checkout-defaults`,
such a list is ignored, and `herd tree` shows it as ignored. In contrast,
`:anchor false` in `:checkout-defaults` disables the default anchor. A list
with no checkout row then fails with
`cannot place projects.json: the default anchor is disabled`; a row that
gives no anchor also inherits this failure. A row can still place that list
at its own anchor:

```clojure
{:checkout-defaults {:anchor false}
 :checkouts [{:list "projects.json" :anchor "/srv/repos"}]}
```

`:checkout-defaults` accepts only `:anchor`, `:use-filters`, and `:vcs`.
`:anchor false` is not valid on a checkout row. `:strip-components` removes
leading path components from each list entry before placing it. A path
ending in `/` instead strips that prefix and ignores entries not starting
with it. A list can be placed by multiple rows.

Inline lists accept only `:clone-url` for the URL. An inline entry with
`:ssh_url`, `:ssh-url` or `:clone_url` is rejected.

herd holds each number in a list as a double. An integer larger than 2^53 is
rounded, so filters and `HERD_REPO_JSON` can see a value that differs from
the file. Write such a number, for example a database ID, as a string. A
number too large for a double, and a string or key that is not valid UTF-8,
cannot be written as JSON. A command that runs in a repository whose entry
holds one fails, as `HERD_REPO_JSON` cannot be written.

Duplicate resolved paths must agree on their clone URL and repository
options; nested repositories are rejected. A repository list file that a
checkout row names and that is missing breaks that placement. A command
fails on it only when its working location is inside the placement's anchor.

### Filters

`:filters` maps names to a Clojure function or a shell command:

```clojure
{:filters {"mine" {:clj (fn [entry] (string/starts-with? (entry "path") "team/"))}
           "healthy" {:sh "test -f .healthy"}}}
```

`{:clj FORM}` defines a list filter. `FORM` is one Clojure form, written as
data and not as a string, that evaluates to a function. To define what the
function uses, write `(do (def ...) (fn [entry] ...))`. A string is an
error. herd calls the function with each entry of the list, as decoded JSON
with string keys, and keeps the entry when the function answers with a value
other than `nil` or `false`. A field a list does not carry reads as `nil`.
The function is compiled in a file of its own, so it cannot reach the
bindings of herd, and an error it raises fails the filter. `{:sh COMMAND}`
defines a checkout filter. `{:sh-git COMMAND :sh-jj COMMAND}` defines one
with a command for each VCS, as `:command-git` and `:command-jj` do for a
custom command; either key can be left out, and a repository whose VCS has
no command does not pass. `:sh` cannot be combined with them. Every
dictionary form can also hold `:doc`, a non-empty string of one line.
`herd completions filters` prints it in place of the form or command, so
shell completion shows it. The help of each command that takes `-f` ends
with the filters that the command can name, each with its `:doc`; a filter
without one shows its name only. Checkout filters run in the checkout and
keep repositories for which the command succeeds.

`{:use STEPS}` defines a list filter in terms of other list filters. `STEPS`
is a non-empty array of strings, written as `:use-filters` writes them: a
filter name, with arguments after a colon, or `"!name"` to keep what that
filter leaves out. The filter keeps what all of its steps keep, as they run
in order. `-x` on it keeps what the whole run leaves out. It takes no
arguments of its own. A step names a list filter, built in or defined, and
not a checkout filter or a shell command. herd raises an error when the
settings load if a step names an unknown filter, or if filters use each
other in a cycle. `:use` cannot be combined with `:sh`, `:sh-git`, `:sh-jj`,
`:clj` or `:any`. Completion shows the `:doc` of the filter, or its steps
without one.

```clojure
{:filters {"frontends" {:use ["path:**/frontends/**" "!vcs:jj"]
                        :doc "Frontend repositories that use Git"}}}
```

`{:any STEPS}` is the same, except that the filter keeps what any of its
steps keeps, and not what all of them keep. It follows the same rules as
`:use`, and a filter can use another that has `:any`, or the other way
round. Completion shows its steps with `or` between them.

```clojure
{:filters {"web" {:any ["path:**/frontends/**" "path:**/web/**"]
                  :doc "Frontend or web repositories"}}}
```

A filter can take arguments, written after a colon: `-f NAME:ARG`. After a
single colon, spaces separate the arguments, so `-f 'NAME:A B'` gives `A`
and `B`. After a longer run of colons, that run does, so `NAME:::A B:::C`
gives `A B` and `C`; this lets an argument hold a space or a colon. An empty
argument is dropped. The arguments are strings. The function of a list
filter is called with the entry and then the arguments, as in
`(fn [entry name] ...)`. A shell command gets them as `$1`, `$2` and so on.
A function that does not take the number of arguments given is an error,
which names the filter and is raised before any repository is asked.

`:use-filters` on a checkout row accepts list filters only. A name written
as `"!name"` keeps what that filter leaves out, as `-x` does. An entry can
give arguments after a colon, as in `"group:platform"` or
`"!group:platform"`. A filter name in `:filters` cannot start with `!` or
contain `:`. `-f` can name list filters, checkout filters, or a shell
command. `clone` accepts list filters only; it rejects checkout filters and
shell commands because it has no checkout in which to run them. List filters
reduce every configured list. Checkout filters and command-line shell
commands run in the selected checkouts. A checkout filter keeps a repository
when it exits with status zero. Checkout filters receive the same `HERD_*`
repository environment as commands; `HERD_COLOR` is always `never` because
filter output is discarded. Multiple list filters run in the order given.

`-x` accepts the same values as `-f` and keeps what they leave out. The `-f`
and `-x` list filters run as one pipeline in the order given; `-x A` keeps
the entries of its input that `A` rejects. With `-x`, a checkout filter or
command keeps a repository when it exits with a status other than zero.
Status 126 and 127 are errors, and a repository that is not checked out is
dropped. `clone` rejects `-x` with a checkout filter or command, as it does
`-f`.

#### Built-in filters

herd has these list filters without any settings. They read the entries of
the repository lists. A filter of the same name in `:filters` or in
`config.clj` replaces the built-in one. They take their arguments as above.
A GLOB is a pattern that must match the whole value. In it, `*` matches any
run of characters but `/`, and `?` matches one character but `/`. `**`
matches any run of characters, `/` included. `**/` does so too, and also
matches nothing, so `**/api` matches `api`, `team/api` and `a/b/api`.
`team/**` matches everything below `team/`. A backslash makes the next
character match as itself. herd does not know what a field holds, so every
filter uses these rules. To match a URL, write `**` where the URL has
slashes, as in `url:**github.com/acme/*`.

| Filter           | Keeps the repositories that                                               |
| ---------------- | ------------------------------------------------------------------------- |
| `vcs:NAME`       | use the VCS `git` or `jj`, as the entry, its row or the defaults set it   |
| `path:GLOB`      | have a `path` that matches GLOB, as in `path:team/*`                      |
| `url:GLOB`       | have a `clone_url` or `ssh_url` that matches GLOB                         |
| `field:KEY=GLOB` | have a field KEY, a string, number or boolean, that matches GLOB          |
| `sample:SAMPLE`  | are in the sample, as `--sample` reads SAMPLE: `sample:10`, `sample:9:20` |

A Clojure file, `config.clj`, beside `config.edn` can define list filters
without an entry in `:filters`, with `define-filter`:

```clojure
(define-filter web
  "Keep the web repository."
  [entry]
  (= (entry "path") "src/web"))
```

The form is `(define-filter NAME [DOCSTRING] PARAMS BODY...)`. It defines
the filter `NAME` as a list filter, as above, from a function of `PARAMS`.
herd finds the filters by running the file, so its top-level code runs on
every command. The first line of the docstring is the `:doc` of the filter.
The file can hold other definitions for the filters to use. A name defined
both here and in `:filters` is an error.

The file can also define a function `configure`, which herd calls once with
the data of `config.edn`, or with an empty map without that file. What it
returns is the settings, the same map as `config.edn` holds, so it can
change or compute them:

```clojure
(defn configure [settings]
  (merge settings {:jobs (count (os/list-dir "/srv"))}))
```

A `configure` can look at the machine it runs on. This one leaves out the
checkout rows whose anchor directory is not there, so one `config.edn`
serves several machines. A relative anchor is below the home directory:

```clojure
(require '[babashka.fs :as fs])

(defn configure [settings]
  (let [home (getenv "HOME")
        directory (fn [anchor]
                    (cond
                      (string/starts-with? anchor "/") anchor
                      (string/starts-with? anchor "~/") (str home (subs anchor 1))
                      :else (str home "/" anchor)))
        present? (fn [row]
                   (let [anchor (:anchor row)]
                     (or (not (string? anchor))
                         (fs/directory? (directory anchor)))))]
    (assoc settings :checkouts (filterv present? (get settings :checkouts [])))))
```

The map is evaluated, so a `:clj` form in it needs a quote,
`'(fn [entry] ...)`, but `define-filter` is simpler. Without `configure`,
the settings are the data. A mistake in the settings is named with the file
that holds them: `config.clj` with `configure`, `config.edn` without.

### Custom commands

`:commands` adds subcommands. A definition needs a description and either
one common command or VCS-specific commands:

```clojure
{:commands {"test" {:command "make test"
                     :description "Run the test suite."
                     :show-output "on-failure"
                     :pager false}
            "status" {:command-git "git status --short"
                      :command-jj "jj status"
                      :description "Show repository status."
                      :show-output "always"}}}
```

Use `:command` for one shell command, or `:command-git` and `:command-jj`
for VCS-specific commands. If omitted, `:show-output` defaults to
`on-failure`, and `:pager` defaults to `false`. `:show-output` accepts
`never`, `on-failure`, `on-success`, or `always`; `:pager` is a boolean. The
protected built-in commands are `clone`, `completions`, `list`, `run`,
`self-update`, and `tree`; they cannot be replaced. `diff` and `fetch` are
default custom commands that herd supplies. When a repository has both
`.git` and `.jj`, herd uses jj. A VCS-specific command is skipped when that
repository has no command for its detected VCS.

Arguments for a custom command come after `--`:

Example:

```clojure
{:commands {"say" {:command "printf '<%s>\\n' \"$@\""
                    :description "Print command arguments."
                    :show-output "always"}}}
```

Run it as follows:

```text
herd say -- "first value" --help ""
```

For a configured command, herd passes these arguments to the shell as
positional parameters. It does not add them to the command string. Use `$1`,
`$2`, or `"$@"` in the command. `"$@"` keeps each argument as a separate
value, including values that contain spaces or begin with `-`. The command
receives three arguments in the example: `first value`, `--help`, and an
empty string. The `--` separator belongs to herd and is not passed to the
command. Arguments before `--` are herd options. Without `--`, a command
argument that is not a herd option is rejected.

A configured definition for `diff` or `fetch` replaces its default
definition.

## Command environment

Commands and checkout filters run with the repository as their working
directory. A program is found through the `PATH` of herd, and a relative
entry of `PATH` names a directory below the repository. A program that is
not found exits 127, and one that cannot be run exits 126. They receive:

| Variable            | Meaning                                                 |
| ------------------- | ------------------------------------------------------- |
| `HERD_COLOR`        | `always` for colored terminal output, otherwise `never` |
| `HERD_CONFIG`       | Absolute path of the configuration in use               |
| `HERD_AT_PATH`      | Resolved selection location                             |
| `HERD_REPO_RELPATH` | Repository path relative to `HERD_AT_PATH`              |
| `HERD_REPO_ANCHOR`  | First configured anchor, or empty                       |
| `HERD_REPO_PATH`    | Repository path as written beneath its anchor           |
| `HERD_REPO_URL`     | Configured clone URL                                    |
| `HERD_REPO_VCS`     | Detected `git` or `jj`                                  |
| `HERD_REPO_JSON`    | The repository's entry in its list, as JSON             |
| `HERD_FIELD_*`      | The scalar fields of that entry, described below        |

`HERD_REPO_JSON` is the entry as a list file holds it, with the path as the
list gives it. The one change is the URL: it is always `clone_url`, so an
entry written with `ssh_url` arrives with `clone_url`, and an entry with
both keeps `clone_url` and loses `ssh_url`. It is `{}` for a repository that
no list names, such as one that `list --extra` finds. A command can read any
field from it, for example with `jq`.

Each string, number or boolean field of the entry is also a variable named
`HERD_FIELD_` and the upper-cased field name, with each run of characters
that are not letters or digits written as one `_`, and none at the ends. A
field `group_path` is `HERD_FIELD_GROUP_PATH`, and `foo::bar` is
`HERD_FIELD_FOO_BAR`. A name never holds two underscores in a row, unless an
object is nested: a field inside an object adds its own name after two
underscores, so `{"owner": {"name": "ann"}}` is `HERD_FIELD_OWNER__NAME`.
Arrays, `null` and objects themselves give no variable. A string that
contains a NUL gives none, since an environment string ends at one. A field
whose name has no letter or digit gives none. `path`, `clone_url` and `vcs`
give none either, because the variables above describe them. When two fields
give the same name, such as `a-b` and `a_b`, neither gets a variable; both
stay in `HERD_REPO_JSON`. `HERD_FIELD_*` variables that herd inherits are
removed, so a variable a command sees always describes its own repository.

`NO_COLOR` disables terminal color. herd sets Git and ssh no-prompt
defaults, but values already present in the environment take precedence.
Each child runs in a session of its own, so it has no controlling terminal,
and a program that opens `/dev/tty` to ask a question fails at once. Child
standard input is `/dev/null` unless the operation supplies another input.
The child leads its own process group.

## Exit behavior

Configuration and usage errors exit 1. An empty selection is not an error
and exits 0. This includes a location with no containing anchor and filters
that remove every repository. A selection error exits 1, for example when a
checkout filter fails with status 127.

A run with any failed repository exits 1. `clone` also exits 1 when a
repository is blocked or its clone fails. A repository that is not checked
out is reported as `not checked out` and does not stop other repositories. A
repository with no matching VCS-specific command is reported as `skipped`.
The first Ctrl-C starts no further repositories, lets active operations
finish, and then exits 130. A second Ctrl-C sends SIGINT to the process
group of each active command, so it reaches the programs the command
started, and exits 130 immediately. The terminal sends Ctrl-C to herd only,
because each command runs in a session of its own. SIGTERM and SIGHUP, which
a closing terminal sends, end herd at once with status 143 and 129. herd
sends the same signal to the process group of each active command first, so
no command runs on unseen.
