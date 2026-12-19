//! The walk: each file under the paths the command line names, in the
//! order of their names' bytes, a directory's files where its name is,
//! with what `.gitignore` files leave out left out.

use alloc::list::List;
use alloc::string::String;
use std::fs::{Fs, Kind};
use std::io::{Error, ErrorKind};

use crate::ignore::{Ignore, Verdict};
use crate::pool::{Found, Job, Shared};

/// A `.gitignore` of a directory the walk is in.
#[derive(Discard)]
struct Level {
    /// Where the directory's path ends, with its `/`, in each path under
    /// it: what's after is the path from the directory.
    from: usize,
    ignore: Ignore,
}

/// Where the walk has got to.
#[derive(Discard)]
pub struct Walk<'a> {
    fs: &'a Fs,
    shared: &'a Shared,
    /// Files and directories whose names start with `.` too.
    hidden: bool,
    /// Whether to read `.gitignore` files.
    ignores: bool,
    /// The `.gitignore`s of the directories it's in, the deepest last.
    levels: List<Level>,
    /// The index of the next thing it finds.
    index: usize,
}

impl<'a> Walk<'a> {
    /// A walk that puts each file it finds in `shared`'s queue.
    pub fn new(fs: &'a Fs, shared: &'a Shared, hidden: bool, ignores: bool) -> Walk<'a> {
        Walk { fs, shared, hidden, ignores, levels: List::new(), index: 0 }
    }

    /// Walks the directory the program is in, whose paths are written
    /// without a `./` before them.
    pub fn here(&mut self) with alloc { self.dir(".", "") }

    /// Walks `path`, from the command line: a directory's files, or the
    /// file. It's searched whatever its name is, or a `.gitignore` says.
    pub fn root(&mut self, path: &str) with alloc {
        match self.fs.metadata(path) {
            Ok(m) if m.kind == Kind::Dir => {
                let mut prefix = String::from(path);
                if !path.ends_with('/') {
                    prefix.push('/');
                }
                self.dir(path, prefix.as_str());
            },
            Ok(_) => self.file(String::from(path)),
            Err(e) => self.fail(String::from(path), e),
        }
    }

    /// Walks the directory at `path`, whose entries' paths are `prefix` and
    /// their names.
    fn dir(&mut self, path: &str, prefix: &str) with alloc {
        if self.shared.stopped() {
            return;
        }
        let entries = match self.fs.read_dir(path) {
            Ok(entries) => entries,
            Err(e) => return self.fail(String::from(path), e),
        };
        let mut ignored = false;
        if self.ignores {
            let mut at = String::from(prefix);
            at.push_str(".gitignore");
            match self.fs.read(at.as_str()) {
                Ok(text) => {
                    let ignore = Ignore::parse(text.as_slice());
                    if !ignore.is_empty() {
                        self.levels.push(Level { from: prefix.len(), ignore });
                        ignored = true;
                    }
                },
                Err(e) if e.kind() == ErrorKind::NotFound => {},
                Err(e) => self.fail(at, e),
            }
        }
        for entry in entries {
            let entry = match entry {
                Ok(entry) => entry,
                Err(e) => {
                    self.fail(String::from(path), e);
                    continue;
                },
            };
            let name = entry.name.as_str();
            if !self.hidden && name.starts_with('.') {
                continue;
            }
            // Links aren't followed, and what's neither a file nor a
            // directory isn't searched.
            let dir = match entry.kind {
                Kind::File => false,
                Kind::Dir => true,
                Kind::Symlink | Kind::Other => continue,
            };
            let mut child = String::from(prefix);
            child.push_str(name);
            if self.ignored(name, child.as_str(), dir) {
                continue;
            }
            if dir {
                let mut inner = String::from(child.as_str());
                inner.push('/');
                self.dir(child.as_str(), inner.as_str());
            } else {
                self.file(child);
            }
        }
        if ignored {
            let _ = self.levels.pop();
        }
    }

    /// Whether a `.gitignore` leaves out the entry named `name` at `path`,
    /// a directory if `dir`: the deepest that says decides.
    fn ignored(&self, name: &str, path: &str, dir: bool) -> bool with {} {
        for level in self.levels.iter().rev() {
            let Some((_, rel)) = path.as_bytes().split_at(level.from) else { continue };
            match level.ignore.verdict(name.as_bytes(), rel, dir) {
                Verdict::Ignored => return true,
                Verdict::Kept => return false,
                Verdict::Unsaid => {},
            }
        }
        false
    }

    /// Puts the file at `path` in the queue.
    fn file(&mut self, path: String) with alloc {
        let index = self.index;
        self.index = core::num::saturating_add(index, 1);
        self.shared.give(Job { index, path });
    }

    /// Says that `e` failed at `path`, in its place among what's found.
    fn fail(&mut self, path: String, e: Error) with alloc {
        let index = self.index;
        self.index = core::num::saturating_add(index, 1);
        self.shared.put(Found { index, path, out: List::new(), selected: false, error: Some(e) });
    }
}
