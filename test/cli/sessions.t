Each command runs in a session of its own, so it has no terminal. What that
changes shows only on a terminal, so on-terminal.py runs herd on one. A
command that hangs ends the test with status 124, after 30 seconds.

  $ command -v python3 > /dev/null || exit 80
  $ . "$TESTDIR/setup.sh"
  $ cd "$HOME"
  $ mkdir -p src/a/.git
  $ cat >"$CONFIG/repos.json" <<'EOF'
  > [{"path": "src/a", "ssh_url": "a-url"}]
  > EOF
  $ export NO_COLOR=1
  $ on_tty() { python3 "$TESTDIR/on-terminal.py" "$@"; }

A command that opens the terminal to ask a question fails at once. With the
terminal of herd it would wait behind the progress display for an answer that
nobody gives.

  $ on_tty herd run --show-output always sh -c 'if { read answer </dev/tty; } 2>/dev/null; then echo asked; else echo refused; fi' |
  >   grep -a -e asked -e refused
  | refused

  $ on_tty herd run sh -c 'exec 3</dev/tty' >/dev/null; echo $?
  1

The terminal sends Ctrl-C to herd alone, since each command is in a session of
its own. The first one lets the command that is running finish, and herd then
exits with the status 130 of an interrupt.

  $ on_tty --interrupt 1 herd run sh -c 'sleep 2; echo done >finished' >/dev/null; echo $?
  130
  $ cat src/a/finished
  done

The second one passes SIGINT on to the command, so it does not finish, and
herd exits at once.

  $ rm -f src/a/finished
  $ gone() { for _ in $(seq 40); do kill -0 "$(cat "$1")" 2>/dev/null || { echo gone; return; }; sleep 0.1; done; echo running; }
  $ on_tty --signal INT@1 --signal INT@2 herd run sh -c 'echo $$ >pid; sleep 20; echo done >finished' >/dev/null; echo $?
  130
  $ gone src/a/pid
  gone
  $ test -e src/a/finished || echo not finished
  not finished

SIGTERM and SIGHUP end herd at once and reach the command too. A closing
terminal sends SIGHUP, and without this the command would run on unseen.
herd exits with 128 plus the number of the signal.

  $ on_tty --signal TERM@1 herd run sh -c 'echo $$ >pid; sleep 20' >/dev/null; echo $?
  143
  $ gone src/a/pid
  gone
  $ on_tty --signal HUP@1 herd run sh -c 'echo $$ >pid; sleep 20' >/dev/null; echo $?
  129
  $ gone src/a/pid
  gone

The signal reaches what the command started, and not only the command.

  $ on_tty --signal TERM@1 herd run sh -c 'sleep 21 & echo $! >pid; wait' >/dev/null; echo $?
  143
  $ gone src/a/pid
  gone
