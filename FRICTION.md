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
  self.buf.len() >= old(self.buf.len())`; `find` gives an index `i <
  s.len() && i >= from`, and the lines are `buf.slice(start..nl)`. Three
  rounds of the checker, each a fact it asked for by name.
- The globs of `.gitignore` (`ignore.t`) are matched by recursion on slices,
  through `first` and `last`, which give `Option<(u8, &[u8])>` from
  `split_at`: no index at all, so nothing to prove.
- Counts that can't overflow in practice, a file's line numbers and the
  walk's indices, are `saturating_add`, and `m.end + 1` of a match at a
  line's end is a `break` instead: "a slice's length and one more" of
  t-libs' log, again.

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
names `walk`, as it should — **bug**, in the note.

## No way to wait but spinning — unsure

A thread that finds the queue empty, with the walk still going, calls
`core::sync::spin()` and looks again: core has no condition variable, and
`Mutex::lock` spins too. Compiled, `spin` is `sched_yield`, and costs
little. Interpreted, the threads take turns, and eleven spinning threads
take eleven turns of every twelve: `apple tests/tree` takes 2.1 s on one
thread and 7.3 s on twelve, of which 1.4 s is checking. So the default is
at most 12 threads, as ripgrep's is, and `tests/run.sh` runs only the runs
on `tests/tree` interpreted.

## The interpreter, on a regex — unsure

`-c e` of `tests/big/lines.txt`, 8,000 lines in 79 KB, takes 45 s in the
interpreter: a Pike VM steps through each byte of the haystack, in every
thread of the program. The runs on `tests/big`, which test reading a file
bigger than the buffer, are compiled only.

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

A directory's entry whose name isn't UTF-8 is an `InvalidData` error in its
place, which tgrep says, `tgrep: DIR: stream did not contain valid UTF-8`,
and ends with 2. ripgrep searches the file. A path of bytes, to open it,
comes once a program needs to: this is the first that might.

## Small things

- **`s.last()?` says nothing of `s.len()`** — gap. `ignore.t`'s `last`
  needs `s.len() - 1`, which `s.last()` being `Some` doesn't prove: it
  asks `s.len() == 0` first, and takes `tail[0]` of `split_at`.
- **No slice patterns** — gap. `match c.paths.as_slice() { [path] => .. }`
  is "a pattern for an array of 1"; it's `(c.paths.len(),
  c.paths.first())`.
- **`Chars` has no `as_str`** — gap. `-j4` wants what's after the `j`;
  the short options are read as bytes, with `str::get` for the value.
- **`b"abc"` is a `&[u8]`, not a `&[u8; 3]`** — unsure. `*b"abcdef"` to
  get an array to change in a test is "a slice can only be behind a
  reference"; it's `List::from_slice`.
- **`loop invariant a, b`** — unsure. Two invariants are `invariant a
  invariant b`, as the reference says; the comma is "expected `{`, found
  `,`", which doesn't say so. `ensures` takes a comma.
- **An `ensures` for `Ok` alone** — unsure. `make_room` makes room or
  gives back an `Err`, and its `ensures self.buf.len() > end - start` has
  to hold on the `Err` too, which it can't: the caller checks again, at
  run time.
- **A parameter named as a function** — by design, as in Rust: `fn
  glob(glob: &[u8], ..)` can't call itself.

## Speed — gap, `regex`'s more than T's

Timed beside ripgrep and GNU grep (the README's "Speed", by
`bench/run.py`): on one thread, 6 to 22 times ripgrep's time on t-lang's
tree and 27 to 115 on Linux's, every line the same. Where it goes:

- Nearly all of it is `regex`'s Pike VM, which adds a thread at every byte
  and steps them all: 28 million `List::push`es for 14 MB. Reading the files
  and splitting them into lines is 0.03 s of t-lang's 0.35.
- The same VM, ported to Rust line for line, takes 11 ns a byte; here it
  takes 22 to 25. `List::push` and `Threads::add` stay calls in T's C, and
  clang told to inline more takes 0.35 s to 0.26.
- ripgrep skips to a literal and searches a buffer of lines at once. A skip
  to the byte a match starts with, 15 lines in a copy of `regex`'s `vm.t`,
  checked as written and took t-lang's tree from 0.37 s to 0.06, against
  ripgrep's 0.036, and Linux's from 36 s to 4.8, against 0.85: what's left
  there is a search started at each of its 39.6 million lines, about 75 ns
  each.
- Twelve threads take its time down 5 times on t-lang's tree, 11 on Linux's,
  with little spinning: 38.6 s of CPU where one thread took 36.6. But an
  alternation, whose lists of threads grow longer, goes only 4 times as
  fast on 12, using 3 times the CPU: glibc's `malloc`, which T's compiled
  programs call, puts the threads to sleep on its locks, 6 to 10 s in the
  kernel for `drivers/net` where one thread spends 0.05. With mimalloc
  preloaded it spends 0.05 s there. `regex` makes those lists anew at every
  search, every line, as its `Cache` can't keep them ("A list's refinement,
  once it's empty" in t-libs' log).

What's next is t-lang's `backlog/regex-speed.md`.
