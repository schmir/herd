"""Run a command with a terminal as its standard output and error.

Usage: on-terminal.py [--columns N] [--interrupt SECONDS]
                      [--signal NAME@SECONDS ...] [--timeout SECONDS]
                      COMMAND [ARGUMENT ...]

Print what the command wrote, with each carriage return and line feed
as a line feed. Exit with the status of the command, or 128 plus the
number of the signal that ended it. With --interrupt, send the command
SIGINT after SECONDS, as a user typing the interrupt key would. With
--signal, send the signal NAME, such as TERM or HUP, after SECONDS since
the start. It can be given again, and --interrupt is --signal INT@SECONDS.
A command that runs on after --timeout seconds, 30 unless given, is killed
and the status is 124, so that a command that hangs fails a test and does
not stop it.

A test uses this for the output that herd writes only to a terminal,
which a test does not have.
"""

import fcntl
import os
import pty
import select
import signal
import struct
import sys
import termios
import time

TIMEOUT_STATUS = 124


def parse(argv: list[str]) -> tuple[int, float, list[tuple[float, int]], list[str]]:
    """Read the options, and return the columns, the timeout, the signals and the command."""
    columns = 80
    timeout = 30.0
    signals: list[tuple[float, int]] = []
    while argv[:1] in (["--columns"], ["--interrupt"], ["--signal"], ["--timeout"]):
        if argv[0] == "--columns":
            columns = int(argv[1])
        elif argv[0] == "--interrupt":
            signals.append((float(argv[1]), signal.SIGINT))
        elif argv[0] == "--timeout":
            timeout = float(argv[1])
        else:
            name, _, seconds = argv[1].partition("@")
            signals.append((float(seconds), signal.Signals["SIG" + name]))
        argv = argv[2:]
    return columns, timeout, sorted(signals), argv


def collect(
    pid: int, fd: int, signals: list[tuple[float, int]], timeout: float
) -> tuple[list[bytes], bool]:
    """Read what the command writes, and send the signals when they are due.

    Return the chunks, and whether the command ran past the timeout, which
    kills it.
    """
    start = time.monotonic()
    chunks: list[bytes] = []
    while True:
        now = time.monotonic() - start
        if now >= timeout:
            os.kill(pid, signal.SIGKILL)
            return chunks, True
        wait = timeout - now
        if signals:
            wait = min(wait, max(0.0, signals[0][0] - now))
        ready, _, _ = select.select([fd], [], [], wait)
        if not ready:
            if signals and time.monotonic() - start >= signals[0][0]:
                os.kill(pid, signals.pop(0)[1])
            continue
        try:
            data = os.read(fd, 65536)
        except OSError:
            return chunks, False
        if not data:
            return chunks, False
        chunks.append(data)


def main(argv: list[str]) -> int:
    """Run the command on a terminal, print its output, and return its status."""
    columns, timeout, signals, command = parse(argv)
    pid, fd = pty.fork()
    if pid == 0:
        # Set the size before the command starts, so that it never sees another.
        fcntl.ioctl(1, termios.TIOCSWINSZ, struct.pack("HHHH", 24, columns, 0, 0))
        os.execvp(command[0], command)  # noqa: S606 - the command is what the test names
    chunks, timed_out = collect(pid, fd, signals, timeout)
    _, status = os.waitpid(pid, 0)
    sys.stdout.buffer.write(b"".join(chunks).replace(b"\r\n", b"\n"))
    sys.stdout.flush()
    if timed_out:
        return TIMEOUT_STATUS
    if os.WIFSIGNALED(status):
        return 128 + os.WTERMSIG(status)
    return os.WEXITSTATUS(status)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
