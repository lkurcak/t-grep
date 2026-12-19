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
search.t:14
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

It's slow: on one thread, 6 to 115 times ripgrep's time. t-libs' `regex`
runs a Pike VM through every byte of every line, where ripgrep skips to a
literal, and searches each line apart, where ripgrep searches a buffer of
lines at once. Making it fast is next, on t-lang's backlog.

Built with `--release` by `t` 0.144.0 (clang 18), beside ripgrep 14.1.0 and
GNU grep 3.11, on a Threadripper PRO 3975WX, the files in memory: seconds,
best of 3, by `bench/run.py`, all three searching every file and printing
the same lines.

t-lang's tree (4,088 files, 14 MB):

| pattern | tgrep | ripgrep | GNU grep | tgrep -j12 | ripgrep -j12 |
|---|---:|---:|---:|---:|---:|
| `-c 'fn [a-z_]+\('` | 0.38 | 0.064 | 0.052 | 0.076 | 0.015 |
| `-c Checker` | 0.37 | 0.036 | 0.040 | 0.074 | 0.011 |
| `-c -i checker` | 0.41 | 0.039 | 0.041 | 0.080 | 0.012 |
| `-c 'Refine\|Checker\|Walk'` | 0.80 | 0.037 | 0.043 | 0.17 | 0.011 |

Linux 6.12 (86,618 files, 1.6 GB):

| pattern | tgrep | ripgrep | GNU grep | tgrep -j12 | ripgrep -j12 |
|---|---:|---:|---:|---:|---:|
| `-c PM_RESUME` | 36.3 | 0.85 | 1.14 | 3.2 | 0.11 |
| `-c '[A-Z]+_RESUME'` | 42.2 | 0.86 | 1.17 | 3.7 | 0.11 |
| `-c 'ERR_SYS\|PME_TURN_OFF\|LINK_REQ_RST\|CFG_BME_EVT'` | 107.4 | 0.93 | 1.96 | 27.0 | 0.12 |
| `'static int'`, 225,511 lines | 34.9 | 1.15 | 1.18 | 3.1 | 0.15 |

The walk isn't what's slow: `-l '^'`, which reads the start of each file,
takes 0.031 s on t-lang's tree, where GNU grep takes 0.032 and ripgrep 0.061.

## Building it

`t build --release -o tgrep main.t`, with a `t` as new as the one
`.github/workflows/t.yml` pins (from
[t-lang's releases](https://github.com/lkurcak/t-lang/releases)).
`tests/run.sh` checks it as CI does.
