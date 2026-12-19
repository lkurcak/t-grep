"""Runs tgrep on a pseudo-terminal, where its lines have their numbers and
paths, numbers and matches are in color, unless it's told otherwise; a
transcript's output is never a terminal, so it can't show this.

    python3 -I tests/terminal.py tests/tgrep
"""

import os
import pty
import sys

ESC = "\x1b"
PATH = ESC + "[35m"
NUMBER = ESC + "[32m"
MATCH = ESC + "[1;31m"
RESET = ESC + "[0m"


def run(argv):
    """What `argv` prints on a terminal, with its `\\r\\n`s as `\\n`s, and
    its status."""
    pid, fd = pty.fork()
    if pid == 0:
        os.execv(argv[0], argv)
    out = b""
    while True:
        try:
            data = os.read(fd, 1 << 16)
        except OSError:
            break
        if not data:
            break
        out += data
    _, status = os.waitpid(pid, 0)
    os.close(fd)
    return out.decode("utf-8", "replace").replace("\r\n", "\n"), os.waitstatus_to_exitcode(status)


def check(argv, want):
    got, status = run(argv)
    if status != 0 or got != want:
        print(f"FAIL: {argv[1:]} ended with {status}, and printed")
        print(repr(got))
        print("where it should print")
        print(repr(want))
        sys.exit(1)


def main():
    tgrep = sys.argv[1]
    a = "tests/tree/a.txt"
    check(
        [tgrep, "apple", a],
        f"{NUMBER}1{RESET}:An {MATCH}apple{RESET} a day.\n"
        f"{NUMBER}2{RESET}:A pine{MATCH}apple{RESET} is no {MATCH}apple{RESET}.\n",
    )
    check(
        [tgrep, "-N", "cherry", "tests/tree/sub"],
        f"{PATH}tests/tree/sub/c.txt{RESET}:{MATCH}cherry{RESET}\n"
        f"{PATH}tests/tree/sub/deep/d.txt{RESET}:deep {MATCH}cherry{RESET}\n",
    )
    check([tgrep, "--color", "never", "day", a], "1:An apple a day.\n")
    check([tgrep, "-c", "apple", a], "2\n")
    check([tgrep, "-l", "apple", a, "tests/tree/b.md"], f"{PATH}{a}{RESET}\n{PATH}tests/tree/b.md{RESET}\n")
    # `-v`'s lines have no matches to color.
    check([tgrep, "-v", "apple", a], f"{NUMBER}3{RESET}:Apples, APPLES!\n{NUMBER}4{RESET}:No fruit here.\n")
    print("terminal: ok")


main()
