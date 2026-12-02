#!/usr/bin/env python3
from __future__ import annotations

import importlib.util
import json
import subprocess
import tempfile
import unittest
from pathlib import Path

SCRIPT_PATH = Path(__file__).with_name("show-unfinished-tests.py")
_spec = importlib.util.spec_from_file_location("show_unfinished_tests", SCRIPT_PATH)
assert _spec is not None and _spec.loader is not None
TOOL = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(TOOL)
EDITOR = "MarkneatEditorTests.EditorWindowTests"


def event(kind: str, test: str = "", message: str = "", known: bool = False) -> str:
    """One record as Swift Testing's event stream writes it."""
    payload: dict = {"kind": kind, "messages": [{"symbol": "default", "text": message}] if message else []}
    if test:
        payload["testID"] = test
    if kind == "issueRecorded":
        payload["issue"] = {"isKnown": known}
    return json.dumps({"kind": "event", "payload": payload, "version": "6.3"})


class ShowUnfinishedTestsTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temporary_directory = tempfile.TemporaryDirectory()
        self.root = Path(self.temporary_directory.name)
        self.temp = self.root / "temp"
        self.temp.mkdir()
        self.logs = self.root / "logs"
        self.stream = self.temp / "swiftpm-test-output-.abc123" / "event-stream-1-MarkneatEditorTests.jsonl"

    def tearDown(self) -> None:
        self.temporary_directory.cleanup()

    def write(self, path: Path, *lines: str) -> None:
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text("".join(f"{line}\n" for line in lines), encoding="utf-8")

    def run_script(self, *extra: str) -> subprocess.CompletedProcess[str]:
        return subprocess.run([str(SCRIPT_PATH), "--logs", str(self.logs), "--temp", str(self.temp), *extra],
                              check=False, capture_output=True, text=True)

    def test_check_fails_when_a_test_process_ended_early(self) -> None:
        finished = f"{EDITOR}/typesText()/EditorWindowTests.swift:10:6"
        merged = self.logs / "test-events.jsonl"
        self.assertEqual(self.run_script("--check").returncode, 1)
        self.write(merged, "")
        self.assertEqual(self.run_script("--check").returncode, 1)
        # Another run's stream left in the temporary folder isn't this one's.
        self.write(self.stream, event("runStarted"), event("testStarted", f"{EDITOR}/old()/EditorWindowTests.swift:1:6"))
        self.write(merged, event("runStarted"), event("testStarted", finished), event("testEnded", finished), event("runEnded"))
        self.assertEqual(self.run_script("--check").returncode, 0)

        # A process that ended partway, its exit status 0, leaves the test it was in open, or between two tests its run.
        self.write(merged, event("runStarted"), event("testStarted", finished),
                   event("testStarted", f"{EDITOR}/rows()/EditorWindowTests.swift:20:6"), event("testEnded", finished),
                   event("runEnded"))
        result = self.run_script("--check")
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn("Started and never ended (1)", result.stdout)
        self.write(merged, event("runStarted"), event("testStarted", finished), event("testEnded", finished))
        result = self.run_script("--check")
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn("1 test product runs started, 0 ended", result.stdout)
        self.assertEqual(self.run_script().returncode, 0)

    def test_names_the_tests_a_killed_run_left_unfinished_and_keeps_its_streams(self) -> None:
        self.write(
            self.stream,
            event("runStarted"),
            event("testStarted", EDITOR, "Suite EditorWindowTests started."),
            event("testStarted", f"{EDITOR}/Nested", "Suite Nested started."),
            event("testStarted", f"{EDITOR}/typesText()/EditorWindowTests.swift:10:6"),
            event("testEnded", f"{EDITOR}/typesText()/EditorWindowTests.swift:10:6", "Test typesText() passed after 1.5 seconds."),
            event("testStarted", f"{EDITOR}/waitsForever()/EditorWindowTests.swift:20:6"),
            event("issueRecorded", f"{EDITOR}/timesOut()/EditorWindowTests.swift:30:6", "Expectation failed: timed out"),
            event("issueRecorded", f"{EDITOR}/flaky()/EditorWindowTests.swift:40:6", "Known: flaky", known=True),
            event("issueRecorded", EDITOR, "Suite trait failed"),
            '{"kind":"event","payload":{"kind":"testSta',
        )

        result = self.run_script()

        self.assertEqual(result.returncode, 0, result.stderr)
        unfinished = result.stdout.split("Started and never ended (1)", 1)[1].split("Issues recorded", 1)[0]
        self.assertIn("waitsForever()", unfinished)
        # Suites, nested ones included, stay open around an unfinished test and only repeat it.
        self.assertNotIn("typesText()", unfinished)
        self.assertNotIn("Nested", unfinished)
        issues = result.stdout.split("Issues recorded (2):", 1)[1]
        self.assertIn("timesOut()/EditorWindowTests.swift:30:6: Expectation failed: timed out", issues)
        self.assertIn(f"{EDITOR}: Suite trait failed", issues)
        self.assertNotIn("flaky", issues)
        self.assertEqual((self.logs / self.stream.name).read_bytes(), self.stream.read_bytes())

    def test_prefers_a_killed_runs_streams_to_an_earlier_merged_one(self) -> None:
        self.write(self.logs / "test-events.jsonl", event("testStarted", "MarkneatKitTests.Old/old()/Old.swift:1:1"))
        self.write(self.stream, event("testStarted", f"{EDITOR}/new()/EditorWindowTests.swift:2:2"))

        result = self.run_script()

        self.assertIn("new()", result.stdout)
        self.assertNotIn("old()", result.stdout)

    def test_reads_the_merged_stream_when_the_run_finished(self) -> None:
        self.write(
            self.logs / "test-events.jsonl",
            event("testStarted", "MarkneatKitTests.ParserTests/parses()/ParserTests.swift:5:6"),
            event("testEnded", "MarkneatKitTests.ParserTests/parses()/ParserTests.swift:5:6", "Test parses() passed after 0.2 seconds."),
        )

        result = self.run_script()

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("Read test-events.jsonl: 1 tests started, 1 ended;", result.stdout)
        self.assertIn("Started and never ended (0), in the order they started:\n  none", result.stdout)

    def test_a_sample_prints_its_main_thread_alone(self) -> None:
        sample = "\n".join([
            "Analysis of sampling swiftpm-testing-helper (pid 1) every 1 millisecond",
            "Call graph:",
            "    100 Thread_1   DispatchQueue_1: com.apple.main-thread  (serial)",
            "    + 100 start",
            "    + ! 100 NSWorkspace.icon(forFile:)",
            "    100 Thread_2   DispatchQueue_15: com.apple.root.default-qos.cooperative  (concurrent)",
            "    + 100 worker",
        ])

        shown = TOOL.main_thread(sample)

        self.assertEqual(shown.splitlines()[0], "    100 Thread_1   DispatchQueue_1: com.apple.main-thread  (serial)")
        self.assertIn("NSWorkspace.icon(forFile:)", shown)
        self.assertNotIn("worker", shown)

    def test_says_where_it_looked_when_the_swift_tests_never_started(self) -> None:
        result = self.run_script()

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(f"No test event streams in {self.logs} or under {self.temp}", result.stdout)


if __name__ == "__main__":
    unittest.main()
