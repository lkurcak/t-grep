# t-grep

`tgrep`: the lines of a tree of files that a regular expression matches, as
[ripgrep](https://github.com/BurntSushi/ripgrep) finds them. A program
written in [T](https://github.com/lkurcak/t-lang), partly to find out
whether T is ready for a real program: it walks directories, reads
`.gitignore` files, matches with t-libs' `regex`, whose every index is
proved, and searches on several threads from a shared queue. What got in
the way is in [FRICTION.md](FRICTION.md).

```text
$ tgrep -n 'Mutex<' *.t
pool.t:37:    jobs: Mutex<Deque<Job>>,
pool.t:44:    printer: Mutex<Printer>,
$ tgrep -c 'fn [a-z_]+\('
args.t:4
ignore.t:10
main.t:2
pool.t:13
search.t:13
walk.t:7
```

`tgrep [OPTIONS] PATTERN [PATH...]` prints each line of the files under
each `PATH` that `PATTERN` matches, after the file's path: of the
directory it's in, if there's no `PATH`, whose files' paths are then written
from it. It ends with 0 if it found a line, 1 if it found none, and 2 if
something failed, which it says in its place among the lines, and goes on.

- It looks in directories and what's in them, in the order of their names'
  bytes, but not what a `.gitignore` of theirs leaves out (`--no-ignore`
  reads none), nor files and directories whose names start with a `.`
  (`--hidden` takes them in). It doesn't follow symbolic links, and skips
  what's neither a file nor a directory. A path named on the command line
  is searched whatever its name is, or a `.gitignore` says.
- A file with a 0 byte in it is binary, and skipped: nothing of it is
  printed. A line that isn't UTF-8 is searched and printed as it is.
- `-i` is ASCII's letters in either case, `-v` the lines that don't match,
  `-w` matches with no letter, digit or `_` just before or after them, `-c`
  how many lines each file has, `-l` the files with one, `-n` and `-N` line
  numbers or not. On a terminal, lines have their numbers, and paths, line
  numbers and matches are in color (`--color auto|always|never`).
- It searches on as many threads as the machine runs at once, up to 12
  (`-j N`), and prints each file's lines together, in the order the walk
  found the files, so what it prints is the same however many there are.

`tgrep --help` says the rest. `main.run` is its transcript: what it prints
for each of its command lines, on `tests/tree`, which `t test` checks.

## Where it isn't ripgrep

- The pattern is t-libs' `regex`'s syntax, Rust's but for captures,
  Unicode's classes, `(?m)`, `(?s)` and `(?x)`. `\w`, `\b` and `-w`'s word
  bytes are ASCII's, as are `-i`'s cases: `-w a` matches the `a` of `πa`,
  where ripgrep's word chars are Unicode's letters, and `-i é` doesn't
  match `É`.
- `-w` is the first match of the pattern at each place, with no word byte
  next to it: `-w 'ab|abc'` doesn't match `abc`, as the match at its start is
  `ab`, followed by `c`. ripgrep's would.
- It reads every `.gitignore` in the tree, in a git repository or not, as
  ripgrep's `--no-require-git` does, but no `.gitignore` above where it
  starts, no `.ignore`, `.git/info/exclude` or global one.
- It reads no input: with no path it searches the directory it's in, and
  `-` is a file of that name.
- Lines are printed `path:number:line`, without ripgrep's headings on a
  terminal, and with no context (`-A`, `-B`, `-C`).

## Speed

For a pattern with a literal in it, on one thread, it takes less than
ripgrep's time on t-lang's tree, and 1.1 to 1.8 times it on Linux's: t-libs'
`regex` looks for the literals every match holds eight bytes at a time, with
no regular expression run, and tgrep searches only the lines it finds one
in. A pattern with none, as the last of each table, is run as `regex`'s
lazy DFA, a look into a table for each byte: less than ripgrep's time on
t-lang's tree and 1.04 times it on Linux's, where the Pike VM it ran before
took 11 to 25. On twelve threads, Linux's tree takes it 1.1 to 1.8 times
ripgrep's time, with up to 2.6 times the CPU of one thread, as its threads
spun while they waited for work. Since `t` 0.149.0 they sleep: `-c
PM_RESUME` in 92,000 files of Rust's crates takes twelve threads 2.1 s of
CPU where it took 4.4, and one thread 1.2.

Built with `--release` by `t` 0.144.0 (clang 18), beside ripgrep 14.1.0 and
GNU grep 3.11, on a Threadripper PRO 3975WX, the files in memory: seconds,
best of 3 or 5, by `bench/run.py`, all three searching every file and
printing the same lines (in the last, ripgrep's `\s` is Unicode's, so its
counts differ in a few files; tgrep's are GNU grep's).

t-lang's tree (4,091 files, 14 MB):

| pattern | tgrep | ripgrep | GNU grep | tgrep -j12 | ripgrep -j12 |
|---|---:|---:|---:|---:|---:|
| `-c 'fn [a-z_]+\('` | 0.036 | 0.065 | 0.052 | 0.013 | 0.016 |
| `-c Checker` | 0.031 | 0.036 | 0.040 | 0.010 | 0.010 |
| `-c -i checker` | 0.033 | 0.039 | 0.041 | 0.011 | 0.011 |
| `-c 'Refine\|Checker\|Walk'` | 0.034 | 0.038 | 0.043 | 0.010 | 0.010 |
| `-c -v e` | 0.047 | 0.079 | 0.046 | 0.011 | 0.017 |
| `'fn '`, 17,249 lines | 0.037 | 0.067 | 0.052 | 0.022 | 0.016 |
| `-c '[A-Za-z0-9_]{5}\s+[A-Za-z0-9_]{5}\s+[A-Za-z0-9_]{5}'` | 0.057 | 0.062 | 0.071 | 0.013 | 0.013 |

Linux 6.12 (86,618 files, 1.6 GB):

| pattern | tgrep | ripgrep | GNU grep | tgrep -j12 | ripgrep -j12 |
|---|---:|---:|---:|---:|---:|
| `-c PM_RESUME` | 0.97 | 0.85 | 1.14 | 0.17 | 0.11 |
| `-c -i pm_resume` | 1.35 | 0.93 | 1.46 | 0.19 | 0.12 |
| `-c '[A-Z]+_RESUME'` | 0.97 | 0.86 | 1.18 | 0.16 | 0.11 |
| `-c 'ERR_SYS\|PME_TURN_OFF\|LINK_REQ_RST\|CFG_BME_EVT'` | 1.72 | 0.94 | 1.98 | 0.21 | 0.12 |
| `'static int'`, 225,511 lines | 1.26 | 1.16 | 1.19 | 0.27 | 0.15 |
| `-c '[A-Za-z0-9_]{5}\s+[A-Za-z0-9_]{5}\s+[A-Za-z0-9_]{5}'` | 3.54 | 3.42 | 4.57 | 0.37 | 0.34 |

The walk is quick: `-l '^'`, which reads the start of each file, takes 0.029
s on t-lang's tree, where GNU grep takes 0.032 and ripgrep 0.062, and 0.68 on
Linux's, where they take 0.72 and 1.63. Before `regex` looked for literals,
tgrep took 6 to 115 times ripgrep's time on one thread: 0.37 s for `-c
Checker`, and 107 for the alternation on Linux's tree; before its lazy DFA,
87 for the pattern of classes.

## Building it

`t build --release -o tgrep main.t`, with a `t` as new as the one
`.github/workflows/t.yml` pins (from
[t-lang's releases](https://github.com/lkurcak/t-lang/releases)).
`tests/run.sh` checks it as CI does.
