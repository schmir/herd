How herd self-update talks to GitHub. A curl that records what it was given
and refuses the request stands in for the network.

  $ . "$TESTDIR/setup.sh"
  $ cat >"$ROOT/bin/curl" <<EOF2
  > #!/bin/sh
  > printf '%s\n' "\$@" >"$ROOT/curl.args"
  > cat >"$ROOT/curl.stdin"
  > echo "curl: (22) The requested URL returned error: \${STATUS:-403}" >&2
  > exit 22
  > EOF2
  $ chmod +x "$ROOT/bin/curl"
  $ unset HERD_RELEASES_URL GH_TOKEN GITHUB_TOKEN

The variables a call sets are its own, which a prefix on a shell function would
not make them. self-update fails every time here, so only what it printed is
of interest.

  $ update() {
  >   (version=
  >    for argument; do
  >      case $argument in *=*) export "$argument" ;; *) version=$argument ;; esac
  >    done
  >    herd self-update $version) || :
  > }

Without a token, GitHub's API may refuse a request for the rate it has had
from one address, and herd says what to do about it. Another refusal gets no
such word.

  $ herd self-update
  Downloading https://api.github.com/repos/schmir/herd/releases/latest
  self-update failed: downloading https://api.github.com/repos/schmir/herd/releases/latest failed: curl: (22) The requested URL returned error: 403; GitHub may be limiting requests, set GH_TOKEN or GITHUB_TOKEN to send a token
  [1]
  $ update STATUS=429 | grep -c 'limiting requests'
  1
  $ update STATUS=404 | grep -c 'limiting requests'
  0
  [1]

The request carries no token, and curl is not told to read a configuration.

  $ cat "$ROOT/curl.args"
  -fsSL
  --proto
  =https,file
  --proto-redir
  =https,file
  https://api.github.com/repos/schmir/herd/releases/latest
  $ test -s "$ROOT/curl.stdin" || echo nothing on stdin
  nothing on stdin

A token goes to curl on its standard input and never on its command line.
GH_TOKEN is the one that counts, as for gh, and one that is empty is none.

  $ update GH_TOKEN=s3cret GITHUB_TOKEN=other > /dev/null
  $ grep -c s3cret "$ROOT/curl.args"
  0
  [1]
  $ grep -x -e '-K' -e '-' "$ROOT/curl.args"
  -K
  -
  $ cat "$ROOT/curl.stdin"
  header = "Authorization: Bearer s3cret"
  $ update GH_TOKEN= GITHUB_TOKEN=other > /dev/null
  $ cat "$ROOT/curl.stdin"
  header = "Authorization: Bearer other"

A token with a quote or a backslash in it cannot end its header early.

  $ update 'GH_TOKEN=a"b\c' > /dev/null
  $ cat "$ROOT/curl.stdin"
  header = "Authorization: Bearer a\"b\\c"

With a token, the refusal for the rate is not the token's to explain. One for
a token that GitHub does not accept is.

  $ update GH_TOKEN=t | grep -c 'limiting requests'
  0
  [1]
  $ update STATUS=401 GH_TOKEN=t | grep -o '; GitHub rejected.*'
  ; GitHub rejected the token in GH_TOKEN or GITHUB_TOKEN
  $ update STATUS=401 | grep -c 'rejected the token'
  0
  [1]

A mirror, which HERD_RELEASES_URL names, never sees the token, nor is it told
anything about GitHub.

  $ update HERD_RELEASES_URL=https://mirror.example/releases GH_TOKEN=s3cret
  Downloading https://mirror.example/releases/latest
  self-update failed: downloading https://mirror.example/releases/latest failed: curl: (22) The requested URL returned error: 403
  $ grep -c -e '-K' -e s3cret "$ROOT/curl.args"
  0
  [1]
  $ test -s "$ROOT/curl.stdin" || echo nothing on stdin
  nothing on stdin

The releases are described beneath HERD_RELEASES_URL, with or without a slash
at its end, and beneath GitHub's when it names nothing. A version names a tag,
as a number with or without its v or as any other word, and a version with a
part for a local build is one.

  $ update HERD_RELEASES_URL= | head -1
  Downloading https://api.github.com/repos/schmir/herd/releases/latest
  $ update HERD_RELEASES_URL=https://mirror.example/r/ | head -1
  Downloading https://mirror.example/r/latest
  $ for version in 1.0.0-rc_1 v2.0.0 nightly 0.4.7.post2.dev0+3a7ff94; do
  >   update HERD_RELEASES_URL=https://mirror.example/r $version | head -1
  > done
  Downloading https://mirror.example/r/tags/v1.0.0-rc_1
  Downloading https://mirror.example/r/tags/v2.0.0
  Downloading https://mirror.example/r/tags/nightly
  Downloading https://mirror.example/r/tags/v0.4.7.post2.dev0+3a7ff94

What cannot be a tag is refused before anything is fetched.

  $ for version in '' ../latest 'v1/x' 'v1 x' 'v1?x' 'v1#x'; do
  >   herd self-update "$version"
  > done
  self-update failed: "" is not a release version
  self-update failed: "../latest" is not a release version
  self-update failed: "v1/x" is not a release version
  self-update failed: "v1 x" is not a release version
  self-update failed: "v1?x" is not a release version
  self-update failed: "v1#x" is not a release version
  [1]
