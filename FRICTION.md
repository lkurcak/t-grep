# Friction log

What got in the way of writing a grep in T, with the code that hit it. Each
entry is labelled:

- **gap**: T should have it;
- **by design**: T leaves it out on purpose, and the entry says what that
  costs here;
- **unsure**: not clear which;
- **works**: something that went better than expected;
- **bug**: the checker is wrong.

The log is evidence for t-lang's plans, not a design for them.

Written against `t` 0.144.0, the first with directories, metadata and an exit
status from `main` (t-lang step 136), and t-libs' `regex` (t-libs#155): the
owner's test of whether T is ready for a real program (a grep of T's, on
t-lang's backlog).

## Nothing panics, and little was said for it — works

`#![warn(implicit_panics)]` with `--deny-warnings` from the first `t check`,
and nothing in it says `with panic`: every index into the buffer, a line, a
glob and an argument is proved. What it took:

- The buffer (`search.t`) is a `List<u8>` read into from `end` on, with
  `start <= end <= buf.len()` as the loop's two invariants. `make_room`
  moves what's kept to the start, or doubles the list, and `ensures
  self.buf.len() >= old(self.buf.len())`; `memchr::find` gives an index `i
  < s.len() && i >= from`, and the lines are `buf.slice(start..nl)`. Three
  rounds of the checker, each a fact it asked for by name.
- The globs of `.gitignore` (`ignore.t`) are matched by recursion on slices,
  through `first` and `last`, which give `Option<(u8, &[u8])>` from
  `split_at`: no index at all, so nothing to prove.
- Counts that can't overflow in practice, a file's line numbers and the
  walk's indices, are `saturating_add`, and `m.end + 1` of a match at a
  line's end is a `break` instead: "a slice's length and one more" of
  t-libs' log, again. Since t 0.145.0 a length is at most the greatest
  `isize`, so one more than it fits.

## Threads on a shared queue — works

The walk puts each file in a `Mutex<Deque<Job>>`, with an `Atomic<usize>`
of how many are in it, which a thread reads before it takes the lock, and an
`Atomic<bool>` that the walk is over; every thread takes files from it, and
what each found goes to a `Mutex<Printer>`, which prints them in the walk's
order from a `Map<usize, Found>` of those that came early (`pool.t`). The
threads borrow the `Shared`, the `Fs` and the `Regex` (`Send + Sync`, from
t-libs' derives), and `for h in handles { h.join(); }` joins them. It went
through the checker as written, and prints the same on 1, 3 and 16 threads,
compiled and interpreted (`main.run`).

## A value's drop at the end of its scope is a use of its borrows — unsure

```rust,ignore
let shared = Shared::new(printer);
let mut walk = Walk::new(&fs, &shared, hidden, ignores);
walk.here();
...
let printer = shared.into_printer();
// error: cannot move out of `shared` while `shared` is borrowed
}
```

`Walk<'a>` holds a `&'a Shared` and a `List<Level>`, and derives
`Discard`; its drop, at the end of `main`, uses the borrow, so `shared`
can't be moved before it. Rust's drop check knows that a struct with no
`Drop` of its own, whose fields' drops don't touch the reference, doesn't
use it there. The threads and the walk went into a function of their own,
`search`, which `main` calls before `into_printer`.

And the note named the wrong value: `{for}` is dropped here (the `for h in
handles`), and, with `handles.free_with(..)` instead, `printer` is dropped
here, at the end of `main`. Cut down to `Walk`, `shared` and `into_n`, it
names `walk`, as it should — **bug**, in the note, fixed in t 0.145.0
(step 137): it names a value dropped after the move that may hold the
reference, `walk`.

## No way to wait but spinning — gap (fixed in t 0.149.0)

**Fixed in t 0.149.0** (t-lang step 141): `core::sync::Condvar`, whose
`wait` calls a closure until it finds what it wants in a mutex, and a
`Mutex` that sleeps. `take` is one line of it, and what was there to get
right by hand is gone: a count of the queue beside it, and reading `walked`
before the look. In 92,000 files of Rust's crates, `-c PM_RESUME`:

| threads | spinning | asleep |
|---:|---:|---:|
| 1 | 1.25 s, 1.3 s of CPU | 1.25, 1.2 |
| 12 | 0.37, 4.4 | 0.40, 2.1 |
| 48 | 0.65, 31.1 | 0.44, 2.6 |

Interpreted, it's no quicker, so the spinning wasn't what made twelve
threads slower there than one: `apple tests/tree` takes 9.2 s on twelve and
5.4 on one.

A thread that finds the queue empty, with the walk still going, calls
`core::sync::spin()` and looks again: core has no condition variable, and
`Mutex::lock` spins too. Compiled, `spin` is `sched_yield`, and costs
little. Interpreted, the threads take turns, and eleven spinning threads
take eleven turns of every twelve: `apple tests/tree` takes 2.1 s on one
thread and 7.3 s on twelve, of which 1.4 s is checking. So the default is
at most 12 threads, as ripgrep's is, and `tests/run.sh` runs only the runs
on `tests/tree` interpreted.

## The interpreter, on a regex — unsure

`-c e` of `tests/big/lines.txt`, 8,000 lines in 79 KB, took 45 s in the
interpreter: a Pike VM steps through each byte of the haystack, in every
thread of the program. Now that `regex` looks for literals first, the
transcript's runs on `tests/big`, which test reading a file bigger than the
buffer, take 10 to 20 s each there, and are still compiled only.

## `-w` wants half a word boundary, or captures — gap

`-w` is a match of the pattern with no word byte just before or after it
(GNU grep's, and ripgrep's since 14). `regex` has `\b`, which needs a word
byte on one side, so `\b(?:-x)\b` won't match `a -x`; and it has no
captures, so `(?:^|\W)(PAT)(?:$|\W)` can't say where `PAT` is. So
`search.t`'s `next` takes each match in turn and looks at its sides, and a
match whose sides fail is given up for one that starts a byte later: never
another end at the same start. `-w 'ab|abc'` doesn't match `abc`, as the
match there is `ab`, followed by `c`; grep and ripgrep match it. Rust's
`regex` has `\b{start-half}` and `\b{end-half}` for this; t-libs' `regex`
could have them, as looks beside `\b`.

## Word bytes are ASCII's — by design (t-libs' `regex`)

`\w`, `\b` and `-i` are ASCII's in `regex`, so `-w` is too: `-w a` matches
the `a` of `πa`, where ripgrep's word chars are Unicode's letters. Of t-lang's
tree, `-w -c a` differs from ripgrep's in two files of `core/float/`, each a
comment with a `πa` in it, and nothing else differs (`-i`, `-v`, `-c`, `-l`,
`-n`, `.gitignore`, hidden files: the same lines, file for file).

## A name that isn't UTF-8 — by design (t-lang step 136, D3)

A directory's entry whose name isn't UTF-8 is an `InvalidFilename` error in
its place (`InvalidData` before t 0.145.0), which tgrep says, `tgrep: DIR:
invalid file name`, and ends with 2. ripgrep searches the file. A path of bytes, to open it,
comes once a program needs to: this is the first that might.

## Small things

- **`s.last()?` says nothing of `s.len()`** — gap, fixed in t 0.145.0.
  `ignore.t`'s `last` needs `s.len() - 1`, which `s.last()` being `Some`
  didn't prove: it asks `s.len() == 0` first, and takes `tail[0]` of
  `split_at`. Now `first` and `last` say `r.is_some() == (self.len() >
  0)`.
- **No slice patterns** — gap, fixed in t 0.151.0. `match
  c.paths.as_slice() { [path] => .. }` was "a pattern for an array of 1",
  so it was `(c.paths.len(), c.paths.first())`.
- **`Chars` has no `as_str`** — gap, fixed in t 0.145.0. `-j4` wants
  what's after the `j`; the short options are read as bytes, with
  `str::get` for the value.
- **`b"abc"` is a `&[u8]`, not a `&[u8; 3]`** — unsure. `*b"abcdef"` to
  get an array to change in a test is "a slice can only be behind a
  reference"; it's `List::from_slice`.
- **`loop invariant a, b`** — unsure, taken in t 0.145.0. Two invariants
  were `invariant a invariant b`, as the reference says; the comma was
  "expected `{`, found `,`", which didn't say so. `ensures` takes a comma.
- **An `ensures` for `Ok` alone** — unsure. `make_room` makes room or
  gives back an `Err`, and its `ensures self.buf.len() > end - start` has
  to hold on the `Err` too, which it can't: the caller checks again, at
  run time.
- **A parameter named as a function** — by design, as in Rust: `fn
  glob(glob: &[u8], ..)` can't call itself.

## Speed — works

Timed beside ripgrep and GNU grep (the README's "Speed", by
`bench/run.py`). On one thread it took 6 to 115 times ripgrep's time:
`regex`'s Pike VM stepped through each byte of each line, 22 to 25 ns a
byte, twice what the same VM ported to Rust takes. Now `regex` looks first
for the literals every match holds, eight bytes at a time with t-libs'
`memchr` (0.06 ns a byte in plain T, with no vector instructions), and
tgrep searches a buffer at a time, running the VM only on a line that
`Regex::candidate` points to: less than ripgrep's time on t-lang's tree,
and 1.1 to 1.8 times it on Linux's, every line the same. And `regex` runs
a pattern as a lazy DFA, as ripgrep does, a look into a table for each
byte: `[A-Za-z0-9_]{5}\s+…`, which has no literal, took 87 s on Linux's
tree on one thread, and takes 3.5, where ripgrep takes 3.4 and GNU grep
4.6. What's left:

- With a literal, the walk and reading the files: 0.69 s of Linux's 0.97
  for `-c PM_RESUME` (ripgrep 0.85); and a needle whose rarest bytes are
  common in the files. The alternation's is `_` or `K`, one byte in 25 of
  Linux's C, and finding each, then looking at four needles there, takes it
  to 1.7 s: ripgrep's Teddy looks for a few bytes of each literal at once,
  with vector instructions. Looking for two places at once, eight bytes at
  a time, was tried and was slower.
- Twelve threads take two and a half times one thread's CPU for a literal,
  2.5 s where one takes 0.97, spinning as they wait. Since t 0.149.0 they
  sleep, and in Rust's crates it's 1.7 times ("No way to wait but
  spinning"). A search no longer makes the VM's lists at each line, which
  put glibc's `malloc` to sleep on its locks: the alternation spent 6 to 10
  s in the kernel in `drivers/net` on 12 threads, and now runs no VM.
