What herd prints only to a terminal: color, the progress display and the
pager. A test has no terminal, so on-terminal.py runs herd on one and prints what it
wrote. The cursor movements of the progress display are dropped from that,
and the rows it redraws are left out where their timing would vary.

  $ command -v python3 > /dev/null || exit 80
  $ . "$TESTDIR/setup.sh"
  $ cd "$HOME"
  $ mkdir -p src/a/.git src/b/.git
  $ cat >"$CONFIG/repos.json" <<'EOF'
  > [{"path": "src/a", "ssh_url": "a-url"}, {"path": "src/b", "ssh_url": "b-url"}]
  > EOF
  $ esc=$(printf '\033')
  $ raw_tty() { python3 "$TESTDIR/on-terminal.py" "$@" | sed "s/$esc\[[0-9]*[JKA]//g"; }
  $ tty() { raw_tty "$@" | sed "s|$ROOT|\$ROOT|g"; }

The result blocks are colored: the heading green for a success and red for a
failure, and the gutter dimmed. A terminal too narrow for a rule after the
path gets none.

  $ tty --columns 21 herd run -j 1 --show-output always sh -c 'echo hi; test "$HERD_REPO_PATH" = src/a' |
  >   grep -a -e "$esc\[3[12]m" -e "$esc\[2m|"
  \x1b[32m✓ $ROOT/home/src/a\x1b[0m (esc)
  \x1b[2m| \x1b[0mhi (esc)
  \x1b[31m✗ $ROOT/home/src/b (exit 1)\x1b[0m (esc)
  \x1b[2m| \x1b[0mhi (esc)

On a terminal wide enough, a rule runs on from the heading to a column short
of the edge, dimmed, and a failure's exit status sits near the end of it. The
rules are shown here as one dash, and the widths of the lines, which do not
change with how long the path is, as numbers.

  $ squeeze() { python3 -c 'import re, sys
  > for line in sys.stdin:
  >     print(re.sub("\u2500+", "-", line.rstrip("\n")))'; }
  $ widths() { python3 -c 'import re, sys
  > for line in sys.stdin:
  >     print(len(re.sub("\x1b\\[[0-9;]*m", "", line.rstrip("\n"))))'; }
  $ raw_tty --columns 300 herd run -j 1 --show-output always sh -c 'echo hi; test "$HERD_REPO_PATH" = src/a' |
  >   grep -a -e '✓' -e '✗' > headings
  $ sed "s|$ROOT|\$ROOT|g" headings | squeeze
  \x1b[32m\xe2\x9c\x93\x1b[0m\x1b[2m - \x1b[0m\x1b[32m$ROOT/home/src/a\x1b[0m\x1b[2m -\x1b[0m (esc)
  \x1b[31m\xe2\x9c\x97\x1b[0m\x1b[2m - \x1b[0m\x1b[31m$ROOT/home/src/b\x1b[0m\x1b[2m -\x1b[0m \x1b[31mexit 1\x1b[0m\x1b[2m -\x1b[0m (esc)
  $ widths <headings
  299
  299

NO_COLOR asks for none of it. The blocks come out plain, as they do off a
terminal.

  $ NO_COLOR=1 tty herd run -j 1 --show-output always sh -c 'echo hi' |
  >   grep -a -e '✓' -e '| '
  ✓ $ROOT/home/src/a
  | hi
  ✓ $ROOT/home/src/b
  | hi
  $ NO_COLOR=1 tty herd run -j 1 --show-output always sh -c 'echo hi' |
  >   grep -a -c "$esc\[3[0-9]m"
  0
  [1]

The progress display counts the work done. Each count appears with the
tally as it stood.

  $ tty herd run -j 1 sleep 0.2 | grep -a -o '^[0-9]/2  [^,]*, [0-9] failed' | sort -u
  0/2  0 succeeded, 0 failed
  1/2  1 succeeded, 0 failed
  2/2  2 succeeded, 0 failed
  $ tty herd run -j 1 sleep 0.2 | tail -1
  2 succeeded, 0 failed, 0 skipped, 0 not checked out

The tally gives way to a narrow terminal.

  $ tty --columns 30 herd run -j 1 sleep 0.2 | grep -a '^2/2'
  2/2  2 succeeded, 0 failed, 0

A repository that has run for more than five seconds shows how long, and a
long path loses its head to fit. Until then its row does not.

  $ tty --columns 30 herd run -j 1 -C src/a sleep 5.6 > progress
  $ ellipsis=$(printf '\342\200\246')
  $ grep -a " 5s $ellipsis/.*src/a\$" progress | head -1 | sed "s/$ellipsis/.../; s/.* 5s/5s/"
  5s .../home/src/a
  $ grep -a -c " [0-4]s " progress
  0
  [1]

On a terminal, a tree goes through the pager, colored: a repository green and
a note dimmed. The pager here is a command that keeps what it is given.

  $ echo "{:pager \"cat >'$ROOT/paged'\"}" >"$CONFIG/config.jdn"
  $ tty herd tree -r
  $ sed "s|$ROOT|\$ROOT|g" "$ROOT/paged"
  $ROOT/home\x1b[2m (repos.json)\x1b[0m (esc)
  └── src/\x1b[2m (2 repositories)\x1b[0m (esc)
      ├── \x1b[32ma\x1b[0m (esc)
      └── \x1b[32mb\x1b[0m (esc)
  $ rm "$ROOT/paged"

--no-pager prints it on the terminal instead, colored the same.

  $ tty herd tree -r --no-pager | sed -n 3p
      ├── \x1b[32ma\x1b[0m (esc)
  $ test -e "$ROOT/paged" || echo no pager ran
  no pager ran

list --tree does the same, with the status of each repository dimmed beside it.

  $ tty herd list --tree
  $ tail -2 "$ROOT/paged"
  ├── \x1b[32ma\x1b[0m\x1b[2m (ok)\x1b[0m (esc)
  └── \x1b[32mb\x1b[0m\x1b[2m (ok)\x1b[0m (esc)
  $ rm "$ROOT/paged"

A placement that cannot be read is red as a whole.

  $ echo "{:pager \"cat >'$ROOT/paged'\" :checkouts [{:list \"gone.json\" :anchor \"/srv\"}]}" >"$CONFIG/config.jdn"
  $ tty herd tree
  $ cat "$ROOT/paged"
  \x1b[31m/srv (gone.json [broken: list file missing])\x1b[0m (esc)
  
  \x1b[31mrepos.json (ignored: no :checkouts row places it)\x1b[0m (esc)
  $ rm "$ROOT/paged"

herd run goes through the pager once it is done, when asked, with the blocks
colored. Nothing is left on the terminal but the progress display and the
count.

  $ echo "{:pager \"cat >'$ROOT/paged'\"}" >"$CONFIG/config.jdn"
  $ tty --columns 21 herd run -j 1 --pager --show-output always echo hi | grep -a -c -e '✓' -e '| '
  0
  [1]
  $ sed "s|$ROOT|\$ROOT|g" "$ROOT/paged"
  \x1b[32m✓ $ROOT/home/src/a\x1b[0m (esc)
  \x1b[2m| \x1b[0mhi (esc)
  
  \x1b[32m✓ $ROOT/home/src/b\x1b[0m (esc)
  \x1b[2m| \x1b[0mhi (esc)
  $ rm "$ROOT/paged"

diff shows its results through the pager without being asked.

  $ tty herd diff > /dev/null
  $ grep -c . "$ROOT/paged"
  262
  $ rm "$ROOT/paged"

With nothing to show, the pager does not start, which would only flash the
screen.

  $ echo "{:pager \"touch '$ROOT/started'; cat >/dev/null\"}" >"$CONFIG/config.jdn"
  $ tty herd run -j 1 --pager --show-output never true | tail -1
  2 succeeded, 0 failed, 0 skipped, 0 not checked out
  $ test -e "$ROOT/started" || echo no pager started
  no pager started

A pager that cannot be found leaves the text printed.

  $ echo '{:pager "herd-no-such-pager 2>/dev/null"}' >"$CONFIG/config.jdn"
  $ tty herd tree -r | sed -n 3p
      ├── \x1b[32ma\x1b[0m (esc)

A pager that quits before it has read everything does not end herd, and a
pager that is turned off leaves the text printed.

  $ echo '{:pager "exit 0"}' >"$CONFIG/config.jdn"
  $ tty herd tree -r
  $ echo '{:pager false}' >"$CONFIG/config.jdn"
  $ tty herd tree -r | sed -n 3p
      ├── \x1b[32ma\x1b[0m (esc)

An interrupt, as the key a user types sends it, stops the run once the
repositories at work are done. herd says how far it got, counts what it did,
and exits with the status 130 of a program an interrupt ended.

  $ mkdir -p src/c/.git src/d/.git
  $ echo '[{"path": "src/c", "ssh_url": "c-url"}, {"path": "src/d", "ssh_url": "d-url"}]' >"$CONFIG/more.json"
  $ echo '{}' >"$CONFIG/config.jdn"
  $ tty --interrupt 1.5 herd run -j 1 sleep 1 | tail -2
  Interrupted after \d of 4 repositories (re)
  \d succeeded, 0 failed, 0 skipped, 0 not checked out (re)
  $ python3 "$TESTDIR/on-terminal.py" --interrupt 1.5 herd run -j 1 sleep 1 > /dev/null
  [130]

An interrupt while the repositories are being selected ends that too.

  $ python3 "$TESTDIR/on-terminal.py" --interrupt 0.7 herd run -f 'sleep 3' true > interrupted
  [130]
  $ grep -a -c '^Interrupted' interrupted
  1
