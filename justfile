set shell := ["bash", "-euo", "pipefail", "-c"]

_SET_HERD_VERSION := '''
HERD_VERSION="${HERD_VERSION:-v$(uvx --quiet uv-dynamic-versioning@0.14.1)}"
export HERD_VERSION
'''
@_default: help

# Show the available project commands.
help:
    @just --list

# The clozy binary. Set CLOZY to use another one.
clozy := env("CLOZY", "clozy")

# The release platforms, as clozy names them.
all_platforms := "linux-x86_64 linux-aarch64 macos-arm64 macos-x86_64 openbsd-arm64 openbsd-amd64 freebsd-arm64 freebsd-amd64"

# Run the program.
[group('dev')]
run *args:
    {{ clozy }} -I src src/herd/main.clj  {{ args }}

[doc('Build the standalone executable in build/.')]
[group('dev')]
build:
    #!/usr/bin/env bash
    set -eu
    {{ _SET_HERD_VERSION }}
    mkdir -p build/
    {{ clozy }} build src/herd/main.clj -o build/herd --with-compiler -I src

# Run the test suite in test/. Some tests run build/herd.
[group('test')]
test: build
    {{ clozy }} -I src -I test tools/run_tests.clj

# Name a release binary to test what ships. pytest runs the files in
# parallel. One test: uv run prysk test/cli/run.t (add -i to accept new output).
[doc('Run the command-line tests in test/cli/ against build/herd or the binary named.')]
[group('test')]
test-cli herd="":
    #!/usr/bin/env bash
    set -euo pipefail
    herd="{{ herd }}"
    if [[ -z "$herd" ]]; then
        just build
        herd=build/herd
    fi
    [[ "$herd" == /* ]] || herd="$PWD/$herd"
    echo "testing $herd" >&2
    HERD="$herd" uv run pytest -q -n auto test/cli

# herd runs commands with `sh -c`, found on PATH, and the message a shell
# gives for an unknown command differs from one shell to the next. Put each
# shell ahead of PATH as `sh` and run the command-line tests under it:
# dash (Debian, Ubuntu), bash (macOS, Fedora), busybox ash (Alpine) and mksh,
# which stands in for OpenBSD's ksh. The devshell provides them. The first
# run uses the system's own /bin/sh: bash 3.2 on macOS, usually dash on Linux.
[doc('Run the command-line tests with each of several shells as sh.')]
[group('test')]
test-cli-shells herd="":
    #!/usr/bin/env bash
    set -euo pipefail
    # Build once here and name the binary, so that test-cli does not build
    # again for each shell, and a build failure is not reported for each.
    herd="{{ herd }}"
    if [[ -z "$herd" ]]; then
        just build
        herd=build/herd
    fi
    bin=$(mktemp -d)
    trap 'rm -rf "$bin"' EXIT
    failed=()
    for shell in /bin/sh dash bash busybox mksh; do
        if ! target=$(command -v "$shell"); then
            echo "skipping $shell: not found" >&2
            continue
        fi
        rm -f "$bin/sh"
        ln -s "$target" "$bin/sh"
        echo "== sh is $shell ($target)" >&2
        if ! PATH="$bin:$PATH" just test-cli "$herd"; then
            failed+=("$shell")
        fi
    done
    if (( ${#failed[@]} )); then
        echo "failed with: ${failed[*]}" >&2
        exit 1
    fi

# Format the tree and run both test suites.
[group('test')]
ci: && test test-cli
    treefmt

# clozy builds each binary from the stubs of its release.
[doc('Build release binaries in dist/PLATFORM/herd with clozy, for all platforms.')]
[group('release')]
dist:
    #!/usr/bin/env bash
    set -eu
    {{ _SET_HERD_VERSION }}
    mkdir -p build
    echo "$HERD_VERSION" > build/version
    for platform in {{ all_platforms }}; do
        echo "== $platform" >&2
        mkdir -p "dist/$platform"
        {{ clozy }} build src/herd/main.clj -o "dist/$platform/herd" \
            --target "$platform" --with-compiler -I src
    done

# The archives are named for the version that the binaries report, which is
# in build/version. HERD_VERSION sets it, as for dist.
[doc('Pack the release archives in dist/archives/, for all platforms.')]
[group('release')]
archives: dist
    tools/make-archives.sh "$(cat build/version)" dist dist/archives
    @ls -l dist/archives

# Build the PyPI wheels in dist/wheels/.
[group('release')]
wheels:
    #!/usr/bin/env bash
    set -eu
    {{ _SET_HERD_VERSION }}
    "{{ just_executable() }}" --justfile "{{ justfile() }}" dist
    uv run python tools/build-wheels.py

# Install the release binary for this machine, as just dist builds it.
[group('dev')]
install: build
    mkdir -p "$HOME/.local/bin"
    install -m 755 build/herd "$HOME/.local/bin/herd"
    @echo "Installed build/herd as $HOME/.local/bin/herd"

# Update the flake inputs and show the resulting dev shell package changes.
[group('maintenance')]
flake-update-diff:
    #!/usr/bin/env bash
    set -euo pipefail
    system=$(nix eval --impure --raw --expr builtins.currentSystem)
    target=".#devShells.${system}.default"
    # Build the dev shell closure before and after updating, then diff the two.
    before=$(nix build --no-link --no-warn-dirty --print-out-paths "$target")
    # Three --quiet flags drop nix below warn level, hiding the "updating
    # lock file" notice; errors still print and still abort the recipe.
    nix flake update --no-warn-dirty --quiet --quiet --quiet
    after=$(nix build --no-link --no-warn-dirty --print-out-paths "$target")
    nix shell nixpkgs#nvd --command nvd diff "$before" "$after"

# Remove build artifacts.
[group('maintenance')]
clean:
    rm -rf build deps dist lib/*.so build.ninja .ninja_log .ninja_deps src/*.egg-info .venv .ruff_cache
    find . -name .git -prune -o -name .jj -prune -o -name __pycache__ -type d -prune -exec rm -rf {} +
