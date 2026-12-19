#!/usr/bin/env python3
"""Times tgrep beside ripgrep and GNU grep on a tree of files.

    python3 -I bench/run.py TREE [--tgrep PATH] [--rounds N] [--threads 1,12] [CASE...]

Each CASE is a name in CASES (all of them if none is given): a pattern and
its options, the same for the three. tgrep and ripgrep run on each number
of threads in --threads; GNU grep has one. All three search the same files:
tgrep and ripgrep with --hidden --no-ignore, GNU grep with -r -I, which
skips what has a 0 byte as the other two do, and LC_ALL=C, so that a line
that isn't UTF-8 isn't binary to it. The runs are warm (one first, not
timed, whose output is kept) and interleaved, round by round, and their
output goes to a pipe: both grep and ripgrep stop at the first match when
it's /dev/null. Prints each one's best and median wall time and its median
CPU time, and whether what it printed is what ripgrep did, sorted.

t-lang's tree and Linux's are what t-lang's `backlog/grep.md` timed:
`git archive` of t-lang's main, and linux-6.12.tar.xz from kernel.org.
"""
import argparse, os, resource, statistics, subprocess, sys, time

# name: (options of all three, the pattern, GNU grep's options and pattern)
CASES = {
    "literal": (["-c"], "PM_RESUME", (["-c", "-F"], "PM_RESUME")),
    "literal-none": (["-c"], "qwertyzzy", (["-c", "-F"], "qwertyzzy")),
    "literal-i": (["-c", "-i"], "pm_resume", (["-c", "-i", "-F"], "pm_resume")),
    "suffix": (["-c"], "[A-Z]+_RESUME", (["-c", "-E"], "[A-Z]+_RESUME")),
    "word": (["-c", "-w"], "PM_RESUME", (["-c", "-w", "-F"], "PM_RESUME")),
    "alternates": (["-c"], "ERR_SYS|PME_TURN_OFF|LINK_REQ_RST|CFG_BME_EVT",
                   (["-c", "-E"], "ERR_SYS|PME_TURN_OFF|LINK_REQ_RST|CFG_BME_EVT")),
    "no-literal": (["-c"], r"[A-Za-z0-9_]{5}\s+[A-Za-z0-9_]{5}\s+[A-Za-z0-9_]{5}",
                   (["-c", "-E"],
                    r"[A-Za-z0-9_]{5}[[:space:]]+[A-Za-z0-9_]{5}[[:space:]]+[A-Za-z0-9_]{5}")),
    "lines": ([], "static int", (["-F"], "static int")),
    "fn": (["-c"], r"fn [a-z_]+\(", (["-c", "-E"], r"fn [a-z_]+\(")),
    "checker": (["-c"], "Checker", (["-c", "-F"], "Checker")),
    "checker-i": (["-c", "-i"], "checker", (["-c", "-i", "-F"], "checker")),
    "self-w": (["-c", "-w"], "self", (["-c", "-w", "-F"], "self")),
    "alt-t": (["-c"], "Refine|Checker|Walk", (["-c", "-E"], "Refine|Checker|Walk")),
    "invert": (["-c", "-v"], "e", (["-c", "-v", "-F"], "e")),
    "lines-fn": ([], "fn ", (["-F"], "fn ")),
    # The walk, opening each file and reading its start: `-l` stops at the
    # first line, which `^` matches.
    "files": (["-l"], "^", (["-l", "-E"], "^")),
}

ALL_FILES = ["--hidden", "--no-ignore"]


def commands(tgrep, name, threads):
    flags, pat, (gflags, gpat) = CASES[name]
    out = {}
    for j in threads:
        out[f"tgrep -j{j}"] = [tgrep, "-j", str(j)] + ALL_FILES + flags + [pat]
        out[f"rg -j{j}"] = ["rg", "-j", str(j), "--no-heading", "--color", "never",
                            "--no-require-git"] + ALL_FILES + flags + [pat]
    out["grep"] = ["grep", "-r", "-I"] + gflags + ["--", gpat]
    return out


def lines(name, text):
    got = text.splitlines()
    if "-c" in CASES[name][0]:
        # GNU grep -c says `path:0` of every file it searched.
        got = [l for l in got if not l.endswith(b":0")]
    return sorted(got)


def run(tree, cmd, env):
    before = resource.getrusage(resource.RUSAGE_CHILDREN)
    start = time.perf_counter()
    p = subprocess.run(cmd, cwd=tree, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                       stdin=subprocess.DEVNULL, env=env)
    wall = time.perf_counter() - start
    after = resource.getrusage(resource.RUSAGE_CHILDREN)
    cpu = (after.ru_utime - before.ru_utime) + (after.ru_stime - before.ru_stime)
    return wall, cpu, p.stdout


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("tree")
    ap.add_argument("cases", nargs="*")
    ap.add_argument("--tgrep", default="tgrep")
    ap.add_argument("--rounds", type=int, default=5)
    ap.add_argument("--threads", default="1,12")
    a = ap.parse_intermixed_args()
    tgrep = os.path.abspath(a.tgrep) if os.sep in a.tgrep else a.tgrep
    threads = [int(t) for t in a.threads.split(",")]
    env = dict(os.environ, LC_ALL="C")
    for name in a.cases or list(CASES):
        cmds = commands(tgrep, name, threads)
        printed, times = {}, {k: [] for k in cmds}
        for r in range(a.rounds + 1):
            for k, cmd in cmds.items():
                wall, cpu, out = run(a.tree, cmd, env)
                if r == 0:
                    printed[k] = lines(name, out)
                else:
                    times[k].append((wall, cpu))
        rg = printed[f"rg -j{threads[0]}"]
        flags, pat, _ = CASES[name]
        print(f"{name}: {' '.join(flags + [repr(pat)])}, {len(rg)} lines")
        for k in cmds:
            walls = [w for w, _ in times[k]]
            cpus = [c for _, c in times[k]]
            same = "same" if printed[k] == rg else f"DIFFERS: {len(printed[k])} lines"
            print(f"  {k:11} best {min(walls):7.3f} s  median {statistics.median(walls):7.3f} s"
                  f"  cpu {statistics.median(cpus):7.3f} s  {same}")
        sys.stdout.flush()


main()
