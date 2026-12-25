# t-grep

`tgrep`, a grep of T's, written in T, the language at `~/repos/t-lang`
(GitHub: lkurcak/t-lang): the owner's test of whether T is ready for a real
program, after coreutils-like ones and t-aoc26 (a grep of T's, on t-lang's
backlog).
Like tcalc, t-libs, t-life and the others, part of its purpose is to find out
what using T is like, here for walking directories, a regex library (t-libs'
`regex`) and threads on a shared queue. Its backlog is t-lang's: what's next
for it, its speed beside ripgrep's too, is in t-lang's `BACKLOG.md`, not
here.

- `main.t` is the program's root: the command line's options, the threads,
  the status it ends with. Modules: `args` (the command line, `--help`'s
  text), `walk` (the tree, in the names' order, with `.gitignore`s and
  hidden names left out), `ignore` (a `.gitignore`'s globs), `pool` (the
  queue of files, the threads' loop, and the `Printer`, which prints each
  file's lines in the walk's order), `search` (one file, a buffer at a time,
  its lines, colors: `regex`'s `candidate` says which line to search,
  and the lines before it are skipped).
- Nothing in it panics: `#![warn(implicit_panics)]` with `--deny-warnings`.
  Keep it so; a test may `#[allow(implicit_panics)]`.
- What it prints is the same however many threads search: each file's
  lines are printed together, in the order the walk found the files. Keep
  it so: `main.run` checks it on 1, 3 and 16.
- `tests/run.sh` runs what CI runs: `t check --deny-warnings`, `t fmt
  --check`, `t test`, which runs the unit tests and the transcript,
  `main.run`, compiled, then the transcript's runs on `tests/tree` again
  interpreted (`t test --interp main.t tests/tree`: those on `tests/big`
  take a minute each there), and `tests/terminal.py` (needs python3), which
  runs the compiled program on a pseudo-terminal, for its line numbers and
  colors. `BLESS=1 tests/run.sh` rewrites the transcript. Files in
  `tests/tree` that its `.gitignore`s leave out are committed with `git add
  -f`.
- Where it differs from ripgrep is the README's "Where it isn't ripgrep":
  keep it true. To compare, run both on a tree with `rg --no-heading
  --color never --no-require-git ARGS < /dev/null` and compare the lines
  sorted. ripgrep reads its input when it isn't a terminal, and without
  `--no-require-git` no `.gitignore` outside a git repository, as in
  `git archive`'s tree.
- Its speed is the README's "Speed": `bench/run.py` times it beside ripgrep
  and GNU grep on a tree, all three on the same files, and says whether each
  printed what ripgrep did. A change to how it searches, or a new `regex`,
  is timed with it on t-lang's tree and Linux's, and the README's tables
  follow; build it with `--release` first.
- CI pins a `t` release (`t-version` + `t-sha256` in .github/workflows/t.yml,
  which calls forge's shared t-ci.yml); forge bumps it after each t-lang
  release. t-libs' `regex` and `memchr` are git dependencies, pinned by the
  same `rev` in `t.toml`.
- `FRICTION.md` is the friction log: label entries gap / by design / unsure
  / works / bug, with the code that hit them. It's evidence for t-lang
  steps, planned in t-lang, not here. Don't change t-lang from here.
