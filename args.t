//! The command line: what to look for, where, and how to say what's found.

use alloc::list::List;
use alloc::string::String;
use core::fmt::Write;
use std::env::Args;

/// When to color what's printed.
#[derive(Copy, Discard, Eq, Debug)]
pub enum When { Auto, Always, Never }

/// What the command line says.
#[derive(Discard)]
pub struct Command {
    /// The pattern.
    pub pattern: &'static str,
    /// Where to look: the directory it's in, if none.
    pub paths: List<&'static str>,
    /// `-i`: ASCII's letters in either case.
    pub ignore_case: bool,
    /// `-v`: the lines that don't match.
    pub invert: bool,
    /// `-w`: matches with no word byte just before or after them.
    pub word: bool,
    /// `-c`: how many lines of each file, not the lines.
    pub count: bool,
    /// `-l`: the files with a line, not the lines.
    pub list: bool,
    /// `-n` or `-N`: line numbers or not; by default, on a terminal.
    pub numbers: Option<bool>,
    /// `--color`.
    pub color: When,
    /// `--hidden`: files and directories whose names start with `.` too.
    pub hidden: bool,
    /// `--no-ignore`: what `.gitignore` files say too.
    pub no_ignore: bool,
    /// `-j N`: how many threads search; by default, as many as the machine
    /// runs at once.
    pub threads: Option<{ n: usize | n >= 1 }>,
}

/// What the command line asks for.
#[derive(Discard)]
pub enum Parsed {
    /// A search.
    Search(Command),
    /// `-h` or `--help`.
    Help,
    /// What's wrong with it.
    Wrong(String),
}

/// How it's used, for `--help`.
pub const USAGE: &str = "usage: tgrep [OPTIONS] PATTERN [PATH...]

Prints the lines of the files under each PATH that PATTERN, a regular
expression, matches: of the directory it's in, if there's no PATH. It looks
in directories and what's in them, but not what a .gitignore of theirs
leaves out, nor files and directories whose names start with a dot, nor
files with a 0 byte in them. It ends with 0 if it found a line, 1 if it
found none, and 2 if something failed.

  -i, --ignore-case      ASCII's letters match in either case
  -v, --invert-match     the lines that don't match
  -w, --word-regexp      matches with no letter, digit or _ just before
                         or after them
  -c, --count            how many lines of each file, not the lines
  -l, --files-with-matches
                         the files with a line, not the lines
  -n, --line-number      each line's number (on a terminal, by default)
  -N, --no-line-number   no line numbers
      --color WHEN       color matches and paths: auto (on a terminal),
                         always or never
      --hidden           files and directories whose names start with .
      --no-ignore        what .gitignore files leave out too
  -j, --threads N        search on N threads (by default, as many as the
                         machine runs at once, up to 12)
  -h, --help             this
";

/// Reads the command line.
pub fn parse(args: &Args) -> Parsed with alloc {
    let mut c = Command {
        pattern: "",
        paths: List::new(),
        ignore_case: false,
        invert: false,
        word: false,
        count: false,
        list: false,
        numbers: None,
        color: When::Auto,
        hidden: false,
        no_ignore: false,
        threads: None,
    };
    let mut pattern: Option<&'static str> = None;
    let mut options = true;
    let mut it = args.iter();
    while let Some(arg) = it.next() {
        if options && arg == "--" {
            options = false;
        } else if options && arg.starts_with("--") {
            let (name, value) = match arg.split_once('=') {
                Some((name, value)) => (name, Some(value)),
                None => (arg, None),
            };
            let flag = match name {
                "--ignore-case" => Some(Flag::IgnoreCase),
                "--invert-match" => Some(Flag::Invert),
                "--word-regexp" => Some(Flag::Word),
                "--count" => Some(Flag::Count),
                "--files-with-matches" => Some(Flag::List),
                "--line-number" => Some(Flag::Numbers),
                "--no-line-number" => Some(Flag::NoNumbers),
                "--hidden" => Some(Flag::Hidden),
                "--no-ignore" => Some(Flag::NoIgnore),
                "--help" => Some(Flag::Help),
                "--color" | "--colour" => Some(Flag::Color),
                "--threads" => Some(Flag::Threads),
                _ => None,
            };
            let Some(flag) = flag else { return wrong(f"no option `{name}`") };
            if flag.takes_value() {
                let value = match value {
                    Some(v) => v,
                    None => match it.next() {
                        Some(v) => v,
                        None => return wrong(f"`{name}` needs a value"),
                    },
                };
                if let Some(e) = c.value(flag, value) {
                    return Parsed::Wrong(e);
                }
            } else if value.is_some() {
                return wrong(f"`{name}` takes no value");
            } else if c.set(flag) {
                return Parsed::Help;
            }
        } else if options && arg.starts_with("-") && arg != "-" {
            // Letters, each an option: `-in`, and `-j4` or `-j 4`.
            let bytes = arg.as_bytes();
            let mut k: usize = 1;
            while k < bytes.len() {
                let l = bytes[k];
                k = k + 1;
                let flag = match l {
                    b'i' => Flag::IgnoreCase,
                    b'v' => Flag::Invert,
                    b'w' => Flag::Word,
                    b'c' => Flag::Count,
                    b'l' => Flag::List,
                    b'n' => Flag::Numbers,
                    b'N' => Flag::NoNumbers,
                    b'h' => Flag::Help,
                    b'j' => Flag::Threads,
                    _ => return wrong(f"no option `{arg}`"),
                };
                if flag.takes_value() {
                    let rest = arg.get(k, arg.len()).unwrap_or("");
                    let value = if !rest.is_empty() {
                        rest
                    } else {
                        match it.next() {
                            Some(v) => v,
                            None => return wrong(f"`{arg}` needs a value"),
                        }
                    };
                    if let Some(e) = c.value(flag, value) {
                        return Parsed::Wrong(e);
                    }
                    break;
                }
                if c.set(flag) {
                    return Parsed::Help;
                }
            }
        } else if pattern.is_none() {
            pattern = Some(arg);
        } else {
            c.paths.push(arg);
        }
    }
    match pattern {
        Some(p) => {
            c.pattern = p;
            Parsed::Search(c)
        },
        None => wrong("no pattern"),
    }
}

/// `Parsed::Wrong` of `what`.
fn wrong<D: core::fmt::Display + Discard>(what: D) -> Parsed with alloc {
    let mut s = String::new();
    s.put(&what);
    Parsed::Wrong(s)
}

/// An option, by what it does.
#[derive(Copy, Discard)]
enum Flag {
    IgnoreCase,
    Invert,
    Word,
    Count,
    List,
    Numbers,
    NoNumbers,
    Hidden,
    NoIgnore,
    Help,
    Color,
    Threads,
}

impl Flag {
    /// Whether a value comes after it.
    fn takes_value(self) -> bool with {} {
        match self {
            Flag::Color | Flag::Threads => true,
            _ => false,
        }
    }
}

impl Command {
    /// Sets what `flag`, which takes no value, says: `true` if it's
    /// `--help`.
    fn set(&mut self, flag: Flag) -> bool with {} {
        match flag {
            Flag::IgnoreCase => self.ignore_case = true,
            Flag::Invert => self.invert = true,
            Flag::Word => self.word = true,
            Flag::Count => self.count = true,
            Flag::List => self.list = true,
            Flag::Numbers => self.numbers = Some(true),
            Flag::NoNumbers => self.numbers = Some(false),
            Flag::Hidden => self.hidden = true,
            Flag::NoIgnore => self.no_ignore = true,
            Flag::Help => return true,
            Flag::Color | Flag::Threads => {},
        }
        false
    }

    /// Sets what `flag` says with `value`, or says what's wrong with it.
    fn value(&mut self, flag: Flag, value: &str) -> Option<String> with alloc {
        match flag {
            Flag::Color => {
                self.color = match value {
                    "auto" => When::Auto,
                    "always" => When::Always,
                    "never" => When::Never,
                    _ => return Some(text(f"`--color` is auto, always or never, not `{value}`")),
                };
            },
            Flag::Threads => match value.parse::<usize>() {
                Ok(n) if n >= 1 => self.threads = Some(n),
                _ => return Some(text(f"`--threads` is a number above 0, not `{value}`")),
            },
            _ => {},
        }
        None
    }
}

/// `what`, written out.
fn text<D: core::fmt::Display + Discard>(what: D) -> String with alloc {
    let mut s = String::new();
    s.put(&what);
    s
}
