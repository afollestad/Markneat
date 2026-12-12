#!/usr/bin/env python3
"""Says where a failed or stalled `scripts/desktop/test.sh` run stopped, from Swift Testing's event streams.

The console log can't: SwiftPM passes test output on through a 16 KB stdio buffer that a killed run never flushes, and
parallel tests interleave. In CI, `test.sh` asks for an event stream in its logs folder, and SwiftPM has each test
product write its own under the temporary folder as it runs, merging them into that file only once every product is
done. So this reads the per-product streams a killed run leaves, or the merged one a finished run wrote, and copies the
per-product ones into the logs folder for upload.

    show-unfinished-tests.py --logs DIRECTORY [--temp DIRECTORY ...] [--sample] [--check]

It lists the tests that started and never ended, and the issues recorded. Swift Testing reports a test started before
it waits for its turn, so behind a test that blocks the main thread, every main-actor test still waiting stays open:
the first listed are the likeliest culprits, and `--sample`, which samples each test process still running into the
logs folder and prints its main thread, shows what the stuck one waits on.

`--check`, for a finished run, reads only its merged stream and exits 1 when a test started and never ended, a test
product's run never did, or the stream has no runs or isn't there: a test process can end partway with `swift test`
still exiting 0 and the process's console output lost, so xcsift counts nothing missing.
"""
from __future__ import annotations

import argparse
import json
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

# A test function's ID ends with its source location (`Module.Suite/name()/File.swift:12:6`); a suite's, nested or not,
# doesn't.
FUNCTION_ID = re.compile(r"/[^/]+\.swift:\d+:\d+$")
LISTED = 30
MERGED = "test-events.jsonl"
# A sample's call graph starts each thread with its sample count and name at this indent.
THREAD = re.compile(r"^    \d+ Thread_")
MAIN_THREAD_LINES = 600


def temp_folders(chosen: list[Path]) -> list[Path]:
    """`chosen`, or where SwiftPM puts temporary files: `$TMPDIR` (Python's choice), else the per-user folder macOS
    gives `NSTemporaryDirectory()`, which Python's fallback, `/tmp`, isn't."""
    if chosen:
        return chosen
    folders = [Path(tempfile.gettempdir())]
    result = subprocess.run(["getconf", "DARWIN_USER_TEMP_DIR"], capture_output=True, text=True, check=False)
    if result.returncode == 0 and result.stdout.strip():
        folders.append(Path(result.stdout.strip()))
    unique: list[Path] = []
    for folder in folders:
        if folder.resolve() not in [known.resolve() for known in unique]:
            unique.append(folder)
    return unique


def streams(temps: list[Path], logs: Path) -> list[Path]:
    """The per-product streams a run left, else the merged one."""
    found = sorted(path for temp in temps for path in temp.glob("swiftpm-test-output-*/event-stream-*.jsonl"))
    merged = logs / MERGED
    return found or ([merged] if merged.is_file() else [])


def events(path: Path) -> list[dict]:
    """The payloads of `path`'s event records; a line cut short by a kill is skipped, and so is a file SwiftPM removed
    once its product finished."""
    found = []
    try:
        with path.open(encoding="utf-8", errors="replace") as file:
            for line in file:
                try:
                    record = json.loads(line)
                except ValueError:
                    continue
                if record.get("kind") == "event":
                    found.append(record.get("payload") or {})
    except FileNotFoundError:
        pass
    return found


def text(payload: dict) -> str:
    return " ".join(message.get("text", "") for message in payload.get("messages") or [])


def report(paths: list[Path]) -> tuple[str, int, int]:
    """What `paths` say; how many tests, and test products' runs, started and never ended (a product's process that
    ended between two tests leaves no test open, but its run); and how many runs started."""
    started: dict[str, None] = {}
    ended: set[str] = set()
    issues: list[str] = []
    runs = [0, 0]
    for path in paths:
        for payload in events(path):
            kind, test = payload.get("kind"), payload.get("testID") or ""
            if kind == "runStarted":
                runs[0] += 1
            elif kind == "runEnded":
                runs[1] += 1
            elif kind == "issueRecorded" and not (payload.get("issue") or {}).get("isKnown"):
                issues.append(f"{test or 'outside any test'}: {text(payload)}")
            elif kind == "testStarted" and FUNCTION_ID.search(test):
                started[test] = None
            elif kind == "testEnded" and FUNCTION_ID.search(test):
                ended.add(test)
    unfinished = [test for test in started if test not in ended]
    lines = [f"Read {', '.join(path.name for path in paths)}: {len(started)} tests started, {len(ended)} ended; "
             f"{runs[0]} test product runs started, {runs[1]} ended."]
    lines.append(f"Started and never ended ({len(unfinished)}), in the order they started:")
    lines += [f"  {test}" for test in unfinished[:LISTED]] or ["  none"]
    lines.append(f"Issues recorded ({len(issues)}):")
    lines += [f"  {issue}" for issue in issues[:LISTED]] or ["  none"]
    return "\n".join(lines), len(unfinished) + max(runs[0] - runs[1], 0), runs[0]


def sample_running(logs: Path) -> list[tuple[str, Path | None, str]]:
    """Samples each Swift Testing process still running into `logs`: its pid, the sample (`None` when sampling failed),
    and what `sample` said."""
    result = subprocess.run(["pgrep", "-f", "swiftpm-testing-helper|xctest"], capture_output=True, text=True, check=False)
    sampled = []
    for pid in result.stdout.split():
        path = logs / f"stalled-{pid}.sample.txt"
        try:
            run = subprocess.run(["sample", pid, "5", "-file", str(path)], capture_output=True, text=True, check=False,
                                 timeout=60)
        except subprocess.TimeoutExpired:
            sampled.append((pid, None, "sample took over a minute"))
            continue
        sampled.append((pid, path if run.returncode == 0 else None, (run.stderr or run.stdout).strip()))
    return sampled


def main_thread(sample: str) -> str:
    """The main thread's call graph from `sample`'s output, where a test blocking it stalls every main-actor test; the
    whole sample stays in the logs folder."""
    lines = sample.splitlines()
    start = next((index for index, line in enumerate(lines) if THREAD.match(line) and "com.apple.main-thread" in line), None)
    if start is None:
        return "\n".join(lines[:100])
    end = next((index for index in range(start + 1, len(lines)) if THREAD.match(lines[index])), len(lines))
    block = lines[start:end]
    return "\n".join(block[:MAIN_THREAD_LINES] + ([f"... {len(block) - MAIN_THREAD_LINES} more lines"] if len(block) > MAIN_THREAD_LINES else []))


def main(arguments: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--logs", type=Path, required=True)
    parser.add_argument("--temp", type=Path, action="append", default=[])
    parser.add_argument("--sample", action="store_true")
    parser.add_argument("--check", action="store_true")
    options = parser.parse_args(arguments)
    # A step timeout kills only the runner's shell, leaving this to flush a block-buffered pipe after the log has closed.
    sys.stdout.reconfigure(line_buffering=True)  # type: ignore[attr-defined]

    if options.check:
        # The run is over, so its merged stream is its own; another's left in the temporary folder isn't.
        merged = options.logs / MERGED
        if not merged.is_file():
            print(f"No {MERGED} in {options.logs}: the Swift tests never wrote their event stream.")
            return 1
        summary, unfinished, runs = report([merged])
        print(summary)
        # Every test product starts and ends a run, though a filter leaves it no tests.
        return 1 if unfinished or not runs else 0

    temps = temp_folders(options.temp)
    paths = streams(temps, options.logs)
    if paths:
        print(report(paths)[0])
    else:
        searched = ", ".join(str(folder) for folder in temps)
        print(f"No test event streams in {options.logs} or under {searched}: the Swift tests never started, or ran without CI=true.")
    options.logs.mkdir(parents=True, exist_ok=True)
    for path in paths:
        if path.parent != options.logs:
            try:
                shutil.copy(path, options.logs / path.name)
            except FileNotFoundError:
                pass
    if options.sample:
        for pid, path, said in sample_running(options.logs):
            if path is None:
                print(f"\nCouldn't sample test process {pid}: {said}")
                continue
            print(f"\nSampled test process {pid}, still running, into {path}; its main thread:")
            print(main_thread(path.read_text(encoding="utf-8", errors="replace")))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
