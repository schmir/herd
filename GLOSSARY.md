# herd

herd runs commands across many repositories that are listed in repository
list files and checked out under configured directories.

## Language

**Repository**: One entry of a repository list, resolved to a path under an
anchor, whether or not it is checked out. _Avoid_: Project, checkout (a
checkout is the on-disk copy of a repository)

**Anchor**: The directory a checkout row resolves the relative paths of its
repository list against. One list can be anchored at several directories.
_Avoid_: Root, base directory

**Repository list**: A JSON file in the configuration directory that lists
repositories by path and clone URL, or an array of them written inline as
the `:list` of a checkout row. The catalog is built from all of them.
_Avoid_: Config file, list file

**Settings file**: `config.jdn`, with `config.janet` beside it for Janet
filters and a function that changes the settings. It holds the filters,
`:checkout-defaults`, checkout rows, job count and custom commands. _Avoid_:
Command config

**State**: Whether a checkout has changes nobody has committed: `:dirty` or
`:clean`. A repository with no checkout has neither. Selection narrows by it
with `--dirty` and `--clean`, which stand for the built-in checkout filters
`dirty` and `clean`. _Avoid_: Status (what is on disk at a repository's
path: ok, missing or blocked)

**Checkout row**: One entry of `:checkouts` in `config.jdn`: it reads a
repository list (`:list`) and places it under an anchor, with its own
filters, stripped path components and repository options. Not a checkout in
the on-disk sense. _Avoid_: Row, source, mapping

**Placement**: A checkout row with its anchor resolved to a directory, as
the code reads a list through it. _Avoid_: Resolved anchor

**Broken placement**: A placement whose list cannot be read: its list file
is missing. It has no known repositories, but all of them lie beneath its
anchor, so only a selection whose location touches that anchor fails.
`herd tree` shows it as broken. _Avoid_: Failed row, disabled placement

**Ignored list**: A list in the configuration directory that nothing places:
`:checkouts` rows are written, none reads it, and `:checkout-defaults` sets
no anchor. It contributes no repositories; `herd tree` lists it as ignored.
_Avoid_: Orphan, unrowed list

**Tree**: What `herd tree` prints: the filesystem the configuration
describes, with the directories placements are anchored at and the
repositories beneath them. Unlike a selection, it covers every anchor.
_Avoid_: Hierarchy, layout

**Tree entry**: A directory line of the tree. A directory that several
placements are anchored at has one entry for each placement, marked with its
list and options and listing only that placement's repositories, so
placements are never merged. What else is below that directory, such as
anchors further down, goes in the entry of a lone placement, and in an entry
with no placement beside several. _Avoid_: Node, branch

**Tree root**: A top-level entry of the tree, shown by its full path. It is
the directory that holds every anchor, or, when no anchor holds the others,
each branch below it. It need not be an anchor, and an anchor need not be a
root. _Avoid_: Anchor (the directory a checkout row resolves paths against)

**Subcommand**: A command of the herd program itself, such as `clone`,
`list`, `run`, `tree` or `completions`, or a custom command. _Avoid_: Verb,
action

**Custom command**: A subcommand that `:commands` in the settings file
defines. It runs a command in each repository, with a `:command` or, per
VCS, a `:command-git` and `:command-jj`. _Avoid_: Alias, task

**Catalog**: Every repository that the repository lists define after their
checkout rows and list filters have been applied. _Avoid_: Registry,
inventory

**Selection**: The repositories a command acts on, chosen from the catalog
by location, then by state and checkout filters. _Avoid_: Matching,
targeting

**Filter registry**: The named filters the settings file defines, each a
list filter or a checkout filter. _Avoid_: Filter table, filter map

**List filter**: A named Janet function of a list entry, and then of the
arguments of the call, that narrows a repository list before it is read into
the catalog. It comes from `:janet` in `config.jdn` or from `define-filter`
in `config.janet`. _Avoid_: Name filter, Janet filter

**Checkout filter**: A filter that decides from a checkout, so it runs in
each checkout that is there and keeps the repository when it succeeds. It is
a shell command (`:sh`, or `:sh-git` and `:sh-jj`), named or given with
`-f`, that exits 0. A repository with no working copy never passes one.
_Avoid_: Shell filter, sh filter, Janet filter
