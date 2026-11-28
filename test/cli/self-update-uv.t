A herd that uv installed as a tool is updated by uv, not by replacing the
file. It is told from one that pip or pipx installed, or one in no
environment at all, by the receipt uv leaves beside it.

  $ . "$TESTDIR/setup.sh"
  $ mkdir -p "$ROOT/env/bin" "$ROOT/fakes"
  $ cp "$HERD" "$ROOT/env/bin/herd"
  $ cat >"$ROOT/fakes/uv" <<EOF2
  > #!/bin/sh
  > printf '%s\n' "\$@" >"$ROOT/uv.args"
  > exit \${FAKE_UV_STATUS:-0}
  > EOF2
  $ chmod +x "$ROOT/fakes/uv"
  $ self_update() { PATH="$ROOT/fakes:$PATH" "$ROOT/env/bin/herd" self-update "$@" 2>&1 | sed "s|$ROOT|\$ROOT|g"; }

In an environment of pip or pipx there is a pyvenv.cfg and no receipt. That
herd is replaced from a release, which here cannot be had.

  $ touch "$ROOT/env/pyvenv.cfg"
  $ HERD_RELEASES_URL="file://$ROOT/none" self_update | tail -1 | cut -c1-40
  self-update failed: downloading file://$

With the receipt, uv installs the latest release.

  $ touch "$ROOT/env/uv-receipt.toml"
  $ self_update
  Running uv tool install --force herd-cli@latest
  $ cat "$ROOT/uv.args"
  tool
  install
  --force
  herd-cli@latest

A version names the release to install, without the v of its tag.

  $ self_update v0.4.4
  Running uv tool install --force herd-cli==0.4.4
  $ self_update 0.4.4rc1
  Running uv tool install --force herd-cli==0.4.4rc1
  $ self_update ../x
  self-update failed: "../x" is not a release version

uv's failure is herd's, and so is having no uv.

  $ (export FAKE_UV_STATUS=3; self_update)
  Running uv tool install --force herd-cli@latest
  self-update failed: uv exited with status 3
  $ PATH="$ROOT/env/bin" "$ROOT/env/bin/herd" self-update 2>&1 | grep -v '^Running'
  self-update failed: uv was not found on PATH
