# Developing herd

## Build

To build from source with Nix:

```sh
nix develop
just install
```

`just install` builds `build/herd` and installs it as `~/.local/bin/herd`.

To enter the development shell with direnv and
[nix-direnv](https://github.com/nix-community/nix-direnv), copy
`.envrc.example` to `.envrc`, then run `direnv allow`.

Without Nix, install `just`, `uv`, `clozy` and `jj`, then run
`just install`. The build uses `clozy build` to pack the program and the
Clojure compiler into one executable. You do not need a C compiler. Set
`CLOZY` to the path of a `clozy` binary to use it instead of the one on
`PATH`.

## Test

Enter the development shell and run the test suite:

```sh
nix develop
just test
```

`just test-cli` runs the command-line tests in `test/cli/` with
[prysk](https://www.prysk.net/) against `build/herd`, or against the binary
it is given, such as a release binary: `just test-cli path/to/herd`.

`just build` runs `clozy build` and writes `build/herd`. The binary reports
the version in `HERD_VERSION`, when it is set. Without it,
`uvx uv-dynamic-versioning@0.14.1` computes the version from the latest tag
with its default format, such as `0.4.6.post2+gb3ae314`, or
`0.4.6.post2.dev0+gb3ae314` when the tree has uncommitted changes. The
default adds a `v`, as in `v0.4.6.post2+gb3ae314`, so that a build of a tag
reports the tag, which `herd self-update` expects. Release builds pass their
tag.

`just run -- ARGS` runs `src/herd/main.clj` with `clozy`, without a build.

`treefmt` formats the sources and the justfile; CI checks that the tree is
already formatted. Useful recipes are listed by `just`. Build artifacts are
stored in `build/` and `dist/`.

`just dist` runs `clozy build --target PLATFORM` for every platform, and
writes `dist/PLATFORM/herd`. It also writes the version to `build/version`.
`clozy` builds each binary from the stubs of its own release, so it does not
compile anything for the target. `just install` installs the binary built by
`just build` for this machine.

## Release

Before a release, rename the `Unreleased` heading in `CHANGELOG.md` to the
new version, such as `## 0.4.6 - 2026-11-18`. The release stops when the
version has no section, and the section becomes the release notes. A post
release, such as `0.4.6.post1`, needs a section of its own. A pre-release
needs none: it gets the section of the version it leads up to, or the
`Unreleased` section, or else the notes GitHub generates. Then tag the
commit and push the tag, for example `v0.4.6`. The `release` workflow runs
the tests, builds the binaries for every platform and does three things with
them, in this order:

- It creates the GitHub release as a draft, with an archive for each
  platform. This is where the BSD binaries are published.
- It publishes the Linux and macOS binaries to PyPI as the package
  `herd-cli`, so `uv tool install herd-cli` gives the command `herd`. The
  name `herd` on PyPI belongs to another project. PyPI has no tags for the
  BSDs. Before the upload, the Linux x86_64 wheel is installed and run.
- It publishes the draft.

A version on PyPI cannot be replaced, so everything that can fail comes
before the upload. If a later step fails, the release stays a draft. Run the
failed jobs again; the draft job replaces a draft that an earlier run left.

`tools/make-archives.sh` packs the release archives and their checksum file.
The `draft` job runs it. `just archives` builds the binaries with
`just dist` and runs it too, so that the archives can be checked before a
release. It writes them to `dist/archives/`, named for the version in
`build/version`. The script needs GNU tar, which the devshell provides.

`tools/build-wheels.py` builds the wheels, one for each platform.
`HERD_VERSION=v0.4.6 just wheels` builds the binaries with `just dist` and
then the wheels. A wheel holds the binary and the license files. The `pypi`
job uses trusted publishing, so there is no token. The project on PyPI names
this repository, the workflow `release.yml` and the GitHub environment
`pypi`. The environment needs no secrets.

A tag such as `v0.4.6rc1` makes a release candidate. Write it as PEP 440
does, without a dash, so that the wheel version matches the tag. A tag that
is not a normalized PEP 440 version, such as `v0.4.6-rc1`, stops the release
before anything is published. The GitHub release of a pre-release, which
includes a development release such as `v0.5.0.dev1`, is marked as one, so
it does not become the latest release, which `herd self-update` installs. uv
skips pre-releases unless it is told otherwise:
`uv tool install --prerelease allow herd-cli`.

`herd self-update` does not replace a herd that `uv tool` installed. It runs
`uv tool install --force` instead, with the version it is given, or with
`herd-cli@latest` when it is given none. The latter also lifts an exact pin.

A version on PyPI cannot be replaced or reused, even after it is deleted. If
a release is wrong, fix it and tag the next version.
