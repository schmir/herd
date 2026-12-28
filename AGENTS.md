# herd development

This file provides guidance to coding agents when working with code in this
repository.

## What this is

`herd` is a CLI that runs commands across many Git/jj repositories. It is
written in Clojure (`src/herd/*.clj`) and runs on `clozy`, a Clojure
interpreter that packs a program and the Clojure compiler into one static
binary. herd ships as a standalone binary for eight platforms. `README.md`
is the user doc, `REFERENCE.md` the command reference, `README-dev.md` the
build and release process, `GLOSSARY.md` the domain vocabulary (Repository,
Anchor, Repository list, Checkout row, Placement, Catalog, Selection, ...).
Use the glossary terms in code and docs, and respect its "Avoid" lists.

## Commands

The repo uses `jj`. Use `jj`, not `git`, for version control. In a fresh
checkout, enter the development shell with `nix develop` (or direnv). It
provides `clozy` and the other tools. Without Nix, install `just`, `uv`,
`clozy` and `jj`. Set `CLOZY` to use another `clozy` binary than the one on
`PATH`.

- `just run -- <args>`: run `src/herd/main.clj` with `clozy`, without a
  build.
- `just build`: build the standalone `build/herd` with `clozy build`.
- `just test`: build, then run the unit tests with
  `clozy -I src -I test tools/run_tests.clj`. The runner loads every
  `test/**/*_test.clj` file; `-v` lists the tests.
- `just test-cli`: prysk tests in `test/cli/*.t` against `build/herd`, run
  through pytest in parallel (pytest-prysk, pytest-xdist), or
  `just test-cli path/to/herd`. One test:
  `HERD=$PWD/build/herd uv run prysk test/cli/run.t`.
- `just test-cli-shells`: the CLI tests under dash, bash, busybox and mksh
  as `sh`.
- `treefmt`: format the Clojure, justfile, Markdown, Python and Nix sources.
  CI checks the formatting.
- `just ci`: format, then run both test suites.
- `just dist`, `just archives`, `just wheels`: release builds for all
  platforms. `just install` installs to `~/.local/bin/herd`.

## Architecture

- `src/herd/main.clj` is the entry point: argument parsing (`babashka.cli`)
  and the subcommands. It bakes `HERD_VERSION` and `THIRD-PARTY-NOTICES`
  into the binary at compile time via macros.
- `clozy build src/herd/main.clj -o build/herd --with-compiler -I src` makes
  the binary. `--target PLATFORM` builds for another platform from the stubs
  of the `clozy` release, so no C compiler is needed. `nix/clozy.nix` pins
  the `clozy` version for the development shell and CI.
- Libraries are the ones that `clozy` embeds, such as `babashka.cli` and
  `babashka.fs`. `clozy.process` runs the subprocesses.
- Configuration: `src/herd/config.clj` reads the user's `config.edn` (the
  settings file: filters, `:checkout-defaults`, `:checkouts` rows, job
  count, custom `:commands`), the user's `config.clj` beside it
  (`define-filter` forms and an optional `configure` function that gets the
  data of `config.edn` and returns the settings), and the JSON repository
  lists. It builds the catalog.
- Selection pipeline: `location.clj` narrows by filesystem location, then
  `stages.clj` narrows by checkout filters (shell commands and the state
  filters `dirty` and `clean`), using `named_filters.clj`,
  `builtin_filters.clj` and `selection.clj`. A list filter is a Clojure
  function of a list entry, from a `:clj` entry or a `define-filter` form in
  the user's `config.clj`. A checkout filter is a shell command (`:sh`, or
  `:sh-git` and `:sh-jj`). Both take the arguments of `-f NAME:ARG`. The
  registry maps each name to an object with the protocols of
  `filter_protocols.clj`: `Filter` (doc and summary), `ListFilter` (a
  function of one entry) and `CheckoutFilter` (a function of one
  repository). `named_filters.clj` makes the list filters and `stages.clj`
  the shell filters. herd evaluates the user's `config.clj` to find the
  filters, so its top-level code runs on every command.
- Execution: `run.clj`, `clone.clj`, `survey.clj` and `sample.clj` do the
  per-repository work through `parallel.clj` (job pool with progress display
  and spinner). `process.clj` wraps subprocesses; commands run with `sh -c`,
  each in a session of its own. `vcs.clj` abstracts jj vs git (jj first for
  colocated repositories).
- Other: `tree.clj` (`herd tree`), `completions.clj`, `discover.clj`,
  `self_update.clj` (does not replace a uv-tool-installed herd),
  `platform.clj` (release platform names), `util.clj` (shared helpers).
- Tests: `test/herd/*_test.clj` are unit tests, named for the module they
  test. `test/cli/*.t` are prysk end-to-end tests; `test/cli/setup.sh` gives
  each test its own home, config directory and local Git remotes.

## Conventions

- Add a `CHANGELOG.md` entry under `Unreleased` for user-visible changes. A
  release renames that heading to the version and date.
- Known defects and gaps go in `KNOWN-ISSUES.md`.
- Write an anonymous function in Clojure as `(fn [x] ...)`. Do not use the
  `#(... %)` shorthand.
- Clojure docstrings and comments in this repo use Simplified Technical
  English (STE100) in plain text, with no RST or Sphinx markup.
