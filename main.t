//! tgrep: the lines of a tree of files that a regular expression matches,
//! as ripgrep finds them, written in T.
#![warn(implicit_panics)]

use alloc::list::List;
use regex::{Options, Regex};
use std::ExitCode;
use std::fs::{Fs, Kind};
use std::thread::Threads;

use args::{Command, Parsed, When};
use pool::{Printer, Shared};
use search::How;
use walk::Walk;

mod args;
mod ignore;
mod pool;
mod search;
mod walk;

fn main(os: std::Os) -> ExitCode with alloc {
    let mut out = os.stdout;
    let mut err = os.stderr;
    let c = match args::parse(&os.args) {
        Parsed::Search(c) => c,
        Parsed::Help => {
            let _ = out.put(&args::USAGE);
            return ExitCode::success();
        },
        Parsed::Wrong(what) => {
            let _ = err.line(&f"tgrep: {what.as_str()}");
            let _ = err.line(&"usage: tgrep [OPTIONS] PATTERN [PATH...]; tgrep --help says more");
            return ExitCode::new(2);
        },
    };
    let re = match Regex::with_options(c.pattern, Options { ignore_case: c.ignore_case }) {
        Ok(re) => re,
        Err(e) => {
            let _ = err.line(&f"tgrep: the pattern: {e}");
            return ExitCode::new(2);
        },
    };
    let fs = os.fs;
    let terminal = out.is_terminal();
    let color = match c.color {
        When::Auto => terminal,
        When::Always => true,
        When::Never => false,
    };
    // A path before each line, but for one file.
    let paths = match (c.paths.len(), c.paths.first()) {
        (1, Some(path)) => match fs.metadata(path) {
            Ok(m) => m.kind == Kind::Dir,
            Err(_) => false,
        },
        _ => true,
    };
    let how = How {
        invert: c.invert,
        word: c.word,
        count: c.count,
        list: c.list,
        numbers: c.numbers.unwrap_or(terminal),
        color,
        paths,
    };
    let threads = os.threads;
    // As many threads as the machine runs at once, up to 12, as ripgrep's
    // are: more spin, waiting for the walk, more than they search.
    let n = match c.threads {
        Some(n) => n,
        None => {
            let n = threads.available();
            if n > 12 { 12 } else { n }
        },
    };
    let shared = Shared::new(Printer::new(out, err));
    search(&threads, n, &shared, &fs, &re, how, &c);
    let mut printer = shared.into_printer();
    printer.flush();
    if printer.failed {
        ExitCode::new(2)
    } else if printer.selected {
        ExitCode::success()
    } else {
        ExitCode::failure()
    }
}

/// Searches what `c` says to, on `n` threads, this one and `n - 1` more.
fn search(threads: &Threads, n: usize, shared: &Shared, fs: &Fs, re: &Regex, how: How, c: &Command)
with alloc
{
    let mut handles = List::new();
    let mut started: usize = 1;
    while started < n {
        handles.push(threads.spawn(move || pool::work(shared, fs, re, how)));
        started = started + 1;
    }
    let mut walk = Walk::new(fs, shared, c.hidden, !c.no_ignore);
    if c.paths.is_empty() {
        walk.here();
    } else {
        for path in c.paths.iter() {
            walk.root(path);
        }
    }
    shared.walked();
    pool::work(shared, fs, re, how);
    for h in handles {
        h.join();
    }
}
