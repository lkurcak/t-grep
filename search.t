//! Searching one file, a buffer at a time.
//!
//! A file is read into a buffer, a piece at a time, and the lines whose
//! `\n` is in it are searched together, or the last once the file has
//! ended. `regex` says where in them a match can first be, by a literal
//! every match holds, which it finds without running its VM, and that
//! line alone is searched; the lines before it have none. What's left of a
//! line at the end of the buffer is moved to its start before the next
//! piece is read after it, and a line longer than the buffer makes it
//! twice as long. A file with a 0 byte in it is binary, and nothing of it
//! is printed.

use alloc::list::List;
use core::io::{Read, Write};
use regex::{Cache, Match, Regex};
use std::fs::Fs;
use std::io::{Error, ErrorKind};

/// How big a buffer starts, in bytes.
const CHUNK: usize = 65536;

/// Colors, as a terminal's escapes: a path's, a line number's and a match's,
/// as ripgrep's are, and none.
const PATH: &[u8] = b"\x1b[35m";
const NUMBER: &[u8] = b"\x1b[32m";
const MATCH: &[u8] = b"\x1b[1;31m";
const RESET: &[u8] = b"\x1b[0m";

/// What's printed of each file, and how: the same for all of them.
#[derive(Copy, Discard, Send, Sync)]
pub struct How {
    /// The lines that don't match, not those that do.
    pub invert: bool,
    /// Only matches with no word byte just before or after them.
    pub word: bool,
    /// How many lines, not the lines.
    pub count: bool,
    /// The file's path, if it has a line, not the lines.
    pub list: bool,
    /// Each line's number before it.
    pub numbers: bool,
    /// Colors, a terminal's.
    pub color: bool,
    /// The file's path before each line.
    pub paths: bool,
}

/// What searching a file found.
#[derive(Copy, Discard, Eq, Debug)]
pub enum Outcome {
    /// Its lines: whether any was printed (or counted).
    Searched(bool),
    /// It has a 0 byte, so nothing of it was printed.
    Binary,
}

/// What a thread searches with, kept from one file to the next: the
/// regex's cache and the buffer.
#[derive(Discard, Send)]
pub struct Searcher { cache: Cache, buf: List<u8> }

/// Where a file's search has got to.
#[derive(Discard)]
struct Lines {
    /// The number of the line it's at, from 1.
    number: u64,
    /// How many lines it's printed.
    selected: u64,
}

impl Searcher {
    /// A searcher, with a buffer of `CHUNK` bytes.
    pub fn new() -> Searcher with alloc {
        Searcher { cache: Cache::new(), buf: List::filled(CHUNK, 0u8) }
    }

    /// Searches the file at `path` for `re`, putting what it prints in
    /// `out`, as `how` says.
    pub fn file(
        &mut self,
        fs: &Fs,
        re: &Regex,
        how: How,
        path: &str,
        out: &mut List<u8>,
    ) -> Result<Outcome, Error> with alloc {
        let mut file = fs.open(path)?;
        let mut lines = Lines { number: 0, selected: 0 };
        // The line not searched yet starts at `start`; what was read ends at
        // `end`.
        let mut start: usize = 0;
        let mut end: usize = 0;
        loop invariant start <= end invariant end <= self.buf.len() {
            if end == self.buf.len() {
                self.make_room(start, end)?;
                end = end - start;
                start = 0;
                if end >= self.buf.len() {
                    // `make_room` made none.
                    return Err(Error::new(ErrorKind::Other));
                }
            }
            let n = match self.buf.as_mut_slice().split_at_mut(end) {
                Some((_, room)) => file.read(room)?,
                None => return Err(Error::new(ErrorKind::Other)),
            };
            if n == 0 {
                // The last line, with no `\n` after it.
                if start < end {
                    let hay = self.buf.slice(0..end);
                    let _ = lines_of(&mut self.cache, re, how, path, hay, start, &mut lines, out);
                }
                break;
            }
            let read = match core::num::checked_add(end, n) {
                Some(read) if read <= self.buf.len() => read,
                // `read` gave more than there was room for.
                _ => return Err(Error::new(ErrorKind::Other)),
            };
            if memchr::find(self.buf.slice(0..read), end, 0).is_some() {
                out.clear();
                return Ok(Outcome::Binary);
            }
            let from = end;
            end = read;
            // The lines that end in what was read: up to its last `\n`.
            if let Some(nl) = memchr::rfind(self.buf.slice(from..end), end - from, b'\n') {
                let last = from + nl;
                let hay = self.buf.slice(0..last + 1);
                if lines_of(&mut self.cache, re, how, path, hay, start, &mut lines, out) {
                    break;
                }
                start = last + 1;
            }
        }
        if how.count && !how.list && lines.selected > 0 {
            if how.paths {
                colored(out, how.color, PATH, path.as_bytes());
                out.push(b':');
            }
            let _ = out.put(&lines.selected);
            out.push(b'\n');
        }
        Ok(Outcome::Searched(lines.selected > 0))
    }

    /// Makes room at the end of the buffer, full up to `end`, keeping what's
    /// from `start` on, which it moves to its start.
    fn make_room(
        &mut self,
        start: usize,
        end: { e: usize | e >= start && e <= self.buf.len() },
    ) -> Result<(), Error> with alloc ensures self.buf.len() >= old(self.buf.len()) {
        let keep = end - start;
        let len = self.buf.len();
        if keep < len / 2 {
            // Half of it at least is free once what's kept is moved.
            shift(self.buf.as_mut_slice(), start, end);
            return Ok(());
        }
        let Some(twice) = core::num::checked_mul(len, 2) else {
            return Err(Error::new(ErrorKind::Other));
        };
        if twice <= keep {
            return Err(Error::new(ErrorKind::Other));
        }
        let mut bigger = List::filled(twice, 0u8);
        if let Some((head, _)) = bigger.as_mut_slice().split_at_mut(keep) {
            head.copy_from_slice(self.buf.slice(start..end));
        }
        self.buf = bigger;
        Ok(())
    }
}

/// Searches the lines of `hay` from `from` on, each up to a `\n`, or the
/// end of `hay` for the last if there's no `\n` there, of the file at
/// `path`, putting what it prints in `out`: `true` once there's no need
/// to search more. Each is searched only if `regex` says a match can be
/// in it: those before that are known to have none.
fn lines_of(
    cache: &mut Cache,
    re: &Regex,
    how: How,
    path: &str,
    hay: &[u8],
    from: usize,
    lines: &mut Lines,
    out: &mut List<u8>,
) -> bool with alloc {
    // Whether the lines with no match are counted, for the numbers of
    // those after them.
    let numbered = how.numbers && !how.count && !how.list;
    let mut pos = from;
    while pos < hay.len() {
        let found = re.candidate(hay, pos);
        // The line it's in starts after the last `\n` before it.
        let start: { s: usize | s <= hay.len() } = match found {
            Some(c) => match memchr::rfind(hay, c, b'\n') {
                Some(nl) if nl >= pos => nl + 1,
                _ => pos,
            },
            None => hay.len(),
        };
        if how.invert {
            // The lines before it, which have no match, so each is printed.
            let before = hay.slice(0..start);
            while pos < start invariant start <= hay.len() {
                let end = match memchr::find(before, pos, b'\n') {
                    Some(nl) => nl,
                    None => start,
                };
                if search_line(cache, re, how, path, hay.slice(pos..end), false, lines, out) {
                    return true;
                }
                pos = if end < start { end + 1 } else { start };
            }
        } else if numbered && pos <= start {
            // The lines before it, which have no match, only counted: each
            // ends at a `\n`, but for the file's last, whose number is
            // never wanted.
            let n = memchr::count(hay.slice(pos..start), b'\n');
            lines.number = core::num::saturating_add(lines.number, n as u64);
        }
        let Some(c) = found else { return false };
        if start >= hay.len() || c < start {
            return false;
        }
        let end = match memchr::find(hay, c, b'\n') {
            Some(nl) => nl,
            None => hay.len(),
        };
        if search_line(cache, re, how, path, hay.slice(start..end), true, lines, out) {
            return true;
        }
        if end >= hay.len() {
            return false;
        }
        pos = end + 1;
    }
    false
}

/// Searches `line`, the next of the file at `path`, putting what it
/// prints in `out`: `true` once there's no need to search more, as for
/// `-l` once a line is found. If not `maybe`, it's known to have no match.
fn search_line(
    cache: &mut Cache,
    re: &Regex,
    how: How,
    path: &str,
    line: &[u8],
    maybe: bool,
    lines: &mut Lines,
    out: &mut List<u8>,
) -> bool with alloc {
    lines.number = core::num::saturating_add(lines.number, 1);
    let matched = if !maybe {
        false
    } else if how.word {
        next(cache, re, line, 0, true).is_some()
    } else {
        cache.is_match(re, line)
    };
    if matched == how.invert {
        return false;
    }
    lines.selected = core::num::saturating_add(lines.selected, 1);
    if how.list {
        colored(out, how.color, PATH, path.as_bytes());
        out.push(b'\n');
        return true;
    }
    if how.count {
        return false;
    }
    if how.paths {
        colored(out, how.color, PATH, path.as_bytes());
        out.push(b':');
    }
    if how.numbers {
        if how.color {
            out.extend_from_slice(NUMBER);
        }
        let _ = out.put(&lines.number);
        if how.color {
            out.extend_from_slice(RESET);
        }
        out.push(b':');
    }
    if how.color && !how.invert {
        colors(cache, re, how.word, line, out);
    } else {
        out.extend_from_slice(line);
    }
    out.push(b'\n');
    false
}

/// Puts `line` in `out` with each match in color.
fn colors(cache: &mut Cache, re: &Regex, word: bool, line: &[u8], out: &mut List<u8>) with alloc {
    // What's been put in `out` ends at `done`, and the next match is
    // looked for from `at`.
    let mut done: usize = 0;
    let mut at: usize = 0;
    while at <= line.len() {
        let Some(m) = next(cache, re, line, at, word) else { break };
        if done <= m.start && m.start <= m.end {
            out.extend_from_slice(line.slice(done..m.start));
            colored(out, true, MATCH, line.slice(m.start..m.end));
            done = m.end;
        }
        // An empty match moves on a byte.
        at = if m.end > m.start {
            m.end
        } else if m.end < line.len() {
            m.end + 1
        } else {
            break;
        };
    }
    if done <= line.len() {
        out.extend_from_slice(line.slice(done..line.len()));
    }
}

/// The first match of `re` in `line` that starts at `at` or after it, and,
/// if `word`, has no word byte just before or after it.
fn next(
    cache: &mut Cache,
    re: &Regex,
    line: &[u8],
    at: { a: usize | a <= line.len() },
    word: bool,
) -> Option<{ m: Match | m.end <= line.len() }> with alloc {
    let mut at = at;
    loop invariant at <= line.len() {
        let m = cache.find_at(re, line, at)?;
        if !word || alone(line, m) {
            return Some(m);
        }
        if m.start >= line.len() || m.start < at {
            return None;
        }
        at = m.start + 1;
    }
}

/// Whether `m` has no word byte just before it, nor just after it, in
/// `line`.
fn alone(line: &[u8], m: Match) -> bool with {} {
    let before = m.start > 0
        && match line.get(m.start - 1) {
            Some(b) => is_word(*b),
            None => false,
        };
    let after = match line.get(m.end) {
        Some(b) => is_word(*b),
        None => false,
    };
    !before && !after
}

/// Whether `b` is a letter, a digit or `_`, ASCII's.
pub fn is_word(b: u8) -> bool with {} {
    (b'a' <= b && b <= b'z') || (b'A' <= b && b <= b'Z') || (b'0' <= b && b <= b'9') || b == b'_'
}

/// Puts `text` in `out`, in `color` if `on`.
fn colored(out: &mut List<u8>, on: bool, color: &[u8], text: &[u8]) with alloc {
    if on {
        out.extend_from_slice(color);
    }
    out.extend_from_slice(text);
    if on {
        out.extend_from_slice(RESET);
    }
}

/// Moves `s[from..to]` to the start of `s`.
fn shift(s: &mut [u8], from: usize, to: { t: usize | t >= from && t <= s.len() }) with {} {
    let mut i: usize = 0;
    while i < to - from {
        s[i] = s[from + i];
        i = i + 1;
    }
}

#[test]
fn words() {
    assert(is_word(b'a') && is_word(b'Z') && is_word(b'5') && is_word(b'_'));
    assert(!is_word(b' ') && !is_word(b'-') && !is_word(0xC3u8));
}

#[test]
fn shifts() {
    let mut s = List::from_slice(b"abcdef");
    shift(s.as_mut_slice(), 4, 6);
    assert_eq(&s.as_slice(), &b"efcdef");
    shift(s.as_mut_slice(), 1, 5);
    assert_eq(&s.as_slice(), &b"fcdeef");
}
