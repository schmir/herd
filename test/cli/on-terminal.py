"""Run a command with a terminal as its standard output and error.

Usage: on-terminal.py [--columns N] [--interrupt SECONDS] COMMAND [ARGUMENT ...]

Print what the command wrote, with each carriage return and line feed
as a line feed. Exit with the status of the command, or 128 plus the
number of the signal that ended it. With --interrupt, send the command
SIGINT after SECONDS, as a user typing the interrupt key would.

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


def main(argv: list[str]) -> int:
    """Run the command on a terminal, print its output, and return its status."""
    columns = 80
    interrupt = None
    while argv[:1] in (["--columns"], ["--interrupt"]):
        if argv[0] == "--columns":
            columns = int(argv[1])
        else:
            interrupt = float(argv[1])
        argv = argv[2:]
    pid, fd = pty.fork()
    if pid == 0:
        # Set the size before the command starts, so that it never sees another.
        fcntl.ioctl(1, termios.TIOCSWINSZ, struct.pack("HHHH", 24, columns, 0, 0))
        os.execvp(argv[0], argv)  # noqa: S606 - the command is what the test names
    deadline = None if interrupt is None else time.monotonic() + interrupt
    chunks = []
    while True:
        timeout = None
        if deadline is not None:
            timeout = max(0, deadline - time.monotonic())
        ready, _, _ = select.select([fd], [], [], timeout)
        if not ready:
            os.kill(pid, signal.SIGINT)
            deadline = None
            continue
        try:
            data = os.read(fd, 65536)
        except OSError:
            break
        if not data:
            break
        chunks.append(data)
    _, status = os.waitpid(pid, 0)
    sys.stdout.buffer.write(b"".join(chunks).replace(b"\r\n", b"\n"))
    sys.stdout.flush()
    if os.WIFSIGNALED(status):
        return 128 + os.WTERMSIG(status)
    return os.WEXITSTATUS(status)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
