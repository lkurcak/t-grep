#!/bin/sh
# Checks t-grep: it type-checks with no warnings (so nothing in it can
# panic: main.t asks for `implicit_panics`), it's formatted, its tests
# pass, with its transcript: what it prints for the command lines in
# main.run is what main.run says, compiled, and in the interpreter for
# those on tests/tree; and on a terminal, its line numbers and colors
# (tests/terminal.py). Run from anywhere; `t` must be on PATH, and python3,
# for the terminal.
# BLESS=1 rewrites main.run with what it prints now.
set -eu
cd "$(dirname "$0")/.."

t check --deny-warnings main.t
t fmt --check ./*.t

if [ "${BLESS:-}" = 1 ]; then
    t test --bless main.t
    exit 0
fi

t test --deny-warnings main.t

# The runs on tests/tree again, in the interpreter, which checks as it goes
# what the checker proved, and runs the threads by turns: the compiled
# program must print just what it does. Not tests/big's, nor those of the
# whole directory, which reach them: its search there takes 10 to 20 s a run.
t test --interp main.t tests/tree

t build -o tests/tgrep main.t
python3 -I tests/terminal.py tests/tgrep
rm tests/tgrep
echo "ok"
