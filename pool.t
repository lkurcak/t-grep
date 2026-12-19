//! Searching on several threads: the walk puts each file it finds in a
//! queue, which every thread takes files from, the walk's too once it's
//! over, and what each file's search found is printed in the order the walk
//! found the files, so that it's the same however many threads there are.

use alloc::deque::Deque;
use alloc::list::List;
use alloc::map::Map;
use alloc::string::String;
use core::io::Write;
use core::sync::{Atomic, Mutex, spin};
use regex::Regex;
use std::fs::Fs;
use std::io::{Error, ErrorKind, Stderr, Stdout};

use crate::search::{How, Outcome, Searcher};

/// A file to search: the `index`th thing the walk found.
#[derive(Discard, Send)]
pub struct Job { pub index: usize, pub path: String }

/// What's to be said of the `index`th thing the walk found: what a file's
/// search printed, whether it printed a line, and what failed.
#[derive(Discard, Send)]
pub struct Found {
    pub index: usize,
    pub path: String,
    pub out: List<u8>,
    pub selected: bool,
    pub error: Option<Error>,
}

/// What the threads share.
#[derive(Discard, Sync)]
pub struct Shared {
    /// The files to search, in the order the walk found them.
    jobs: Mutex<Deque<Job>>,
    /// How many are in `jobs`: a thread can look without the lock.
    left: Atomic<usize>,
    /// Whether the walk is over, so that no more come.
    walked: Atomic<bool>,
    /// Whether to stop: what's printed goes nowhere now.
    stop: Atomic<bool>,
    printer: Mutex<Printer>,
}

impl Shared {
    /// What the threads share, printing with `printer`.
    pub fn new(printer: Printer) -> Shared {
        Shared {
            jobs: Mutex::new(Deque::new()),
            left: Atomic::new(0),
            walked: Atomic::new(false),
            stop: Atomic::new(false),
            printer: Mutex::new(printer),
        }
    }

    /// Puts `job` in the queue.
    pub fn give(&self, job: Job) with alloc {
        self.jobs.lock(|q| {
            q.push_back(job);
            let _ = self.left.fetch_add(1);
        });
    }

    /// Says the walk is over.
    pub fn walked(&self) { self.walked.store(true) }

    /// Whether to stop.
    pub fn stopped(&self) -> bool { self.stop.load() }

    /// Prints `found` once all that came before it is.
    pub fn put(&self, found: Found) with alloc {
        if self.printer.lock(|p| p.put(found)) {
            self.stop.store(true);
        }
    }

    /// The printer, once the threads are done.
    pub fn into_printer(self) -> Printer {
        let Shared { jobs, left: _, walked: _, stop: _, printer } = self;
        let _ = jobs;
        printer.into_inner()
    }

    /// The next file to search, if there's one now.
    fn take(&self) -> Option<Job> {
        if self.left.load() == 0 {
            return None;
        }
        self.jobs.lock(|q| {
            let job = q.pop_front();
            if job.is_some() {
                let _ = self.left.fetch_sub(1);
            }
            job
        })
    }
}

/// Searches the files in the queue, until the walk is over and there are
/// none left.
pub fn work(shared: &Shared, fs: &Fs, re: &Regex, how: How) with alloc {
    let mut searcher = Searcher::new();
    loop {
        // Read before the queue is looked at: if the walk was over then,
        // an empty queue stays empty.
        let walked = shared.walked.load();
        if shared.stopped() {
            return;
        }
        match shared.take() {
            Some(job) => {
                let found = search(&mut searcher, fs, re, how, job);
                shared.put(found);
            },
            None => {
                if walked {
                    return;
                }
                spin();
            },
        }
    }
}

/// What searching `job`'s file found.
fn search(searcher: &mut Searcher, fs: &Fs, re: &Regex, how: How, job: Job) -> Found with alloc {
    let Job { index, path } = job;
    let mut out = List::new();
    match searcher.file(fs, re, how, path.as_str(), &mut out) {
        Ok(Outcome::Searched(selected)) => Found { index, path, out, selected, error: None },
        Ok(Outcome::Binary) => Found { index, path, out, selected: false, error: None },
        Err(e) => Found { index, path, out, selected: false, error: Some(e) },
    }
}

/// What prints what's found, in order, and says how it went.
#[derive(Discard, Send)]
pub struct Printer {
    out: Stdout,
    err: Stderr,
    /// The index of the next to print.
    next: usize,
    /// What's come before it's next.
    waiting: Map<usize, Found>,
    /// Whether a file had a line.
    pub selected: bool,
    /// Whether something failed.
    pub failed: bool,
    /// Whether the output failed: nothing more is printed.
    closed: bool,
}

impl Printer {
    /// A printer to `out`, and `err` for what fails.
    pub fn new(out: Stdout, err: Stderr) -> Printer {
        Printer {
            out,
            err,
            next: 0,
            waiting: Map::new(),
            selected: false,
            failed: false,
            closed: false,
        }
    }

    /// Prints `found` once all that came before it is: `true` if the
    /// output has failed, so it's time to stop.
    fn put(&mut self, found: Found) -> bool with alloc {
        if found.index == self.next {
            self.print(found);
        } else {
            let _ = self.waiting.insert(found.index, found);
        }
        while let Some(found) = self.waiting.remove(&self.next) {
            self.print(found);
        }
        self.closed
    }

    /// Prints `found`, the next.
    fn print(&mut self, found: Found) {
        self.next = core::num::saturating_add(self.next, 1);
        if found.selected {
            self.selected = true;
        }
        if !self.closed && !found.out.is_empty() {
            if let Err(e) = self.out.write_all(found.out.as_slice()) {
                self.closed = true;
                if e.kind() != ErrorKind::BrokenPipe {
                    self.failed = true;
                    let _ = self.err.line(&f"tgrep: the output: {e}");
                }
            }
        }
        if let Some(e) = found.error {
            self.failed = true;
            // Errors in their place among the lines, on a terminal.
            let _ = self.out.flush();
            let _ = self.err.line(&f"tgrep: {found.path.as_str()}: {e}");
        }
    }

    /// Writes out what's waiting to be.
    pub fn flush(&mut self) {
        if !self.closed {
            if let Err(e) = self.out.flush() {
                if e.kind() != ErrorKind::BrokenPipe {
                    self.failed = true;
                    let _ = self.err.line(&f"tgrep: the output: {e}");
                }
            }
        }
    }
}
