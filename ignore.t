//! What a `.gitignore` says, and whether a path is in it.
//!
//! Each line is a glob, as git reads it: `*` is any bytes but `/`, `?` one
//! byte but `/`, `[a-z]` and `[!a-z]` one byte in a class or not, `\` makes
//! the byte after it stand for itself, and `**` is any directories, as
//! `**/x`, `x/**` and `x/**/y`. A `!` before a glob says a path it matches
//! isn't ignored after all, and a `/` after one that it matches directories
//! alone. A glob with a `/` before or in it is matched against the path from
//! the `.gitignore`'s directory; one without, against a name alone, at any
//! depth. The last line that matches says what's done.

use alloc::list::List;

/// One line of a `.gitignore`.
#[derive(Discard, Send, Sync)]
struct Rule {
    glob: List<u8>,
    /// A `!` before it: what it matches isn't ignored after all.
    negated: bool,
    /// A `/` after it: it matches directories alone.
    dirs: bool,
    /// A `/` before or in it: it's matched against the path from the
    /// `.gitignore`'s directory, not a name.
    anchored: bool,
}

/// What a `.gitignore` says, line by line.
#[derive(Discard, Send, Sync)]
pub struct Ignore { rules: List<Rule> }

/// What a `.gitignore` says of a path.
#[derive(Copy, Discard, Eq, Debug)]
pub enum Verdict {
    /// A line that matches it says it's ignored.
    Ignored,
    /// A line with a `!` that matches it says it isn't.
    Kept,
    /// No line matches it.
    Unsaid,
}

impl Ignore {
    /// What the `.gitignore` that holds `text` says.
    pub fn parse(text: &[u8]) -> Ignore with alloc {
        let mut rules = List::new();
        let mut rest = text;
        while !rest.is_empty() {
            let (line, after) = line(rest);
            if let Some(rule) = rule(line) {
                rules.push(rule);
            }
            rest = after;
        }
        Ignore { rules }
    }

    /// Whether it has no rules.
    pub fn is_empty(&self) -> bool with {} { self.rules.is_empty() }

    /// What it says of the entry named `name`, at `path` from the
    /// `.gitignore`'s directory, a directory if `dir`.
    pub fn verdict(&self, name: &[u8], path: &[u8], dir: bool) -> Verdict with {} {
        for rule in self.rules.iter().rev() {
            if rule.dirs && !dir {
                continue;
            }
            let against = if rule.anchored { path } else { name };
            if glob(rule.glob.as_slice(), against, true) {
                return if rule.negated { Verdict::Kept } else { Verdict::Ignored };
            }
        }
        Verdict::Unsaid
    }
}

/// The first line of `text`, without its `\n` or `\r\n`, and what's after
/// it.
fn line<'a>(text: &'a [u8]) -> (&'a [u8], &'a [u8]) with {} {
    for (i, b) in text.iter().enumerate() {
        if *b == b'\n' {
            let Some((head, tail)) = text.split_at(i) else { break };
            return match tail {
                [_, after @ ..] => (trim_cr(head), after),
                [] => (trim_cr(head), tail),
            };
        }
    }
    (trim_cr(text), core::slice::empty())
}

/// `s` without a `\r` at its end.
fn trim_cr<'a>(s: &'a [u8]) -> &'a [u8] with {} {
    match s {
        [init @ .., b'\r'] => init,
        _ => s,
    }
}

/// The rule a line says, if it says one: not if it's empty, or a comment.
fn rule(line: &[u8]) -> Option<Rule> with alloc {
    let mut glob = trim_spaces(line);
    let mut negated = false;
    match glob {
        [] | [b'#', ..] => return None,
        [b'!', rest @ ..] => {
            negated = true;
            glob = rest;
        },
        _ => {},
    }
    let mut dirs = false;
    if let [init @ .., b'/'] = glob {
        dirs = true;
        glob = init;
    }
    let mut anchored = false;
    if let [b'/', rest @ ..] = glob {
        anchored = true;
        glob = rest;
    }
    if glob.contains(&b'/') {
        anchored = true;
    }
    if glob.is_empty() {
        return None;
    }
    Some(Rule { glob: List::from_slice(glob), negated, dirs, anchored })
}

/// `line` without the spaces at its end, but one a `\` keeps.
fn trim_spaces<'a>(line: &'a [u8]) -> &'a [u8] with {} {
    let mut s = line;
    while let [init @ .., b' '] = s {
        if let [.., b'\\'] = init {
            return s;
        }
        s = init;
    }
    s
}

/// Whether `pattern` matches all of `s`: `start` if it's at the start of `s`
/// or just after a `/`, where `**` is any directories.
fn glob(pattern: &[u8], s: &[u8], start: bool) -> bool with {} {
    match pattern {
        [] => s.is_empty(),
        // `x/**`: everything in `x`.
        [b'*', b'*'] if start => true,
        // `**/x`: `x` in any directory, or in none.
        [b'*', b'*', b'/', inner @ ..] if start => any_depth(inner, s),
        // Any bytes but `/`.
        [b'*', rest @ ..] => {
            let mut s = s;
            loop {
                if glob(rest, s, false) {
                    return true;
                }
                match s {
                    [b, tail @ ..] if *b != b'/' => s = tail,
                    _ => return false,
                }
            }
        },
        [b'?', rest @ ..] => match s {
            [b, tail @ ..] if *b != b'/' => glob(rest, tail, false),
            _ => false,
        },
        [b'[', rest @ ..] => match class(rest) {
            Some((class, after)) => match s {
                [b, tail @ ..] if *b != b'/' && in_class(class, *b) => glob(after, tail, false),
                _ => false,
            },
            // A `[` with no `]` stands for itself.
            None => literal(b'[', rest, s),
        },
        // Any other byte stands for itself, as one after a `\` does.
        [b'\\', b, rest @ ..] | [b, rest @ ..] => literal(*b, rest, s),
    }
}

/// Whether `s` starts with `b`, and `rest` matches what's after it.
fn literal(b: u8, rest: &[u8], s: &[u8]) -> bool with {} {
    match s {
        [c, tail @ ..] if *c == b => glob(rest, tail, b == b'/'),
        _ => false,
    }
}

/// Whether `glob` matches `s` from its start or from just after any `/` in
/// it: `**/` before `glob`.
fn any_depth(inner: &[u8], s: &[u8]) -> bool with {} {
    let mut s = s;
    loop {
        if glob(inner, s, true) {
            return true;
        }
        // On to just after the next `/`.
        loop {
            match s {
                [b'/', tail @ ..] => {
                    s = tail;
                    break;
                },
                [_, tail @ ..] => s = tail,
                [] => return false,
            }
        }
    }
}

/// The class at the start of `glob`, just after its `[`, up to its `]`, and
/// what's after that, or `None` if it has no `]`. A `]` first in it is one
/// of its bytes.
fn class<'a>(glob: &'a [u8]) -> Option<(&'a [u8], &'a [u8])> with {} {
    let mut i: usize = 0;
    let mut escaped = false;
    for (j, b) in glob.iter().enumerate() {
        if escaped {
            escaped = false;
        } else if *b == b'\\' {
            escaped = true;
        } else if *b == b']' && j > i {
            let (class, [_, after @ ..]) = glob.split_at(j)? else { return None };
            return Some((class, after));
        } else if j == i && (*b == b'!' || *b == b'^') {
            // A `]` just after a `!` is one of its bytes too.
            i = j + 1;
        }
    }
    None
}

/// Whether `b` is in `class`, what's between a `[` and its `]`.
fn in_class(class: &[u8], b: u8) -> bool with {} {
    let (negated, mut rest) = match class {
        [b'!' | b'^', rest @ ..] => (true, rest),
        _ => (false, class),
    };
    let mut found = false;
    while let Some((lo, after)) = escaped(rest) {
        rest = after;
        let mut hi = lo;
        if let [b'-', range @ ..] = rest && let Some((h, after)) = escaped(range) {
            hi = h;
            rest = after;
        }
        if lo <= b && b <= hi {
            found = true;
        }
    }
    found != negated
}

/// The first byte of `s`, or the one after a `\` there, and the rest.
fn escaped<'a>(s: &'a [u8]) -> Option<(u8, &'a [u8])> with {} {
    match s {
        [b'\\', b, rest @ ..] | [b, rest @ ..] => Some((*b, rest)),
        [] => None,
    }
}

#[test]
fn globs() {
    let cases: [(&str, &str, bool); 30] = [
        ("*.o", "a.o", true),
        ("*.o", "a.c", false),
        ("*.o", ".o", true),
        ("*", "", true),
        ("a*", "a/b", false),
        ("a?c", "abc", true),
        ("a?c", "a/c", false),
        ("a?c", "ac", false),
        ("[ab]x", "bx", true),
        ("[ab]x", "cx", false),
        ("[!ab]x", "cx", true),
        ("[^ab]x", "ax", false),
        ("[a-c]", "b", true),
        ("[a-c]", "d", false),
        ("[]a]", "]", true),
        ("[!]a]", "]", false),
        ("[x", "[x", true),
        ("\\*", "*", true),
        ("\\*", "a", false),
        ("**/foo", "foo", true),
        ("**/foo", "a/b/foo", true),
        ("**/foo", "a/b/foox", false),
        ("foo/**", "foo/a/b", true),
        ("foo/**", "foo", false),
        ("a/**/b", "a/b", true),
        ("a/**/b", "a/x/y/b", true),
        ("a/**/b", "a/x/y/c", false),
        ("a**b", "axxb", true),
        ("a**b", "a/b", false),
        ("doc/*.txt", "doc/x/a.txt", false),
    ];
    for (g, s, want) in cases.iter() {
        if glob(g.as_bytes(), s.as_bytes(), true) != *want {
            panic(g);
        }
    }
}

#[test]
fn rules() {
    let ignore = Ignore::parse(b"# a comment\n*.o\n!keep.o\nbuild/\n/top\nsrc/*.tmp  \n\\#hash\n");
    let cases: [(&str, &str, bool, Verdict); 11] = [
        ("a.o", "x/a.o", false, Verdict::Ignored),
        ("keep.o", "x/keep.o", false, Verdict::Kept),
        ("build", "x/build", true, Verdict::Ignored),
        ("build", "x/build", false, Verdict::Unsaid),
        ("top", "top", false, Verdict::Ignored),
        ("top", "x/top", false, Verdict::Unsaid),
        ("a.tmp", "src/a.tmp", false, Verdict::Ignored),
        ("a.tmp", "x/src/a.tmp", false, Verdict::Unsaid),
        ("#hash", "#hash", false, Verdict::Ignored),
        ("# a comment", "# a comment", false, Verdict::Unsaid),
        ("a.c", "a.c", false, Verdict::Unsaid),
    ];
    for (name, path, dir, want) in cases.iter() {
        let got = ignore.verdict(name.as_bytes(), path.as_bytes(), *dir);
        assert_eq(&got, want);
    }
}
