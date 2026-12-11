import Foundation
import Synchronization
import Testing

import MarkneatKit
@testable import MarkneatKitMac
import MarkneatTestSupport

/// The real runner against `/bin/sh`, `/bin/echo`, and `/bin/sleep`, which every macOS install has. The sleeps run far
/// longer than any test should, so a runner whose timeout broke can't pass once one ends; the time limit records an
/// issue for a test still waiting.
@Suite(.timeLimit(.minutes(5)))
struct ProcessCommandRunnerTests {
    @Test
    func capturesBothStreamsAndTheExitCode() async throws {
        let result = try await ProcessCommandRunner().run(
            URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "printf out; printf err >&2; exit 3"],
            currentDirectory: nil,
            timeout: .seconds(30)
        )

        #expect(result.exitCode == 3)
        #expect(result.standardOutputText == "out")
        #expect(result.standardErrorText == "err")
    }

    @Test
    func argumentsAreNeverShellExpanded() async throws {
        let result = try await ProcessCommandRunner().run(
            URL(fileURLWithPath: "/bin/echo"),
            arguments: ["$HOME", "a;b", "*"],
            currentDirectory: nil,
            timeout: .seconds(30)
        )

        #expect(result.standardOutputText == "$HOME a;b *\n")
    }

    @Test
    func anExpiredTimeoutThrows() async {
        // The injected sleep returns at once, so the timeout fires without waiting on the clock. The timer still waits for
        // a free cooperative thread, which a busy test run can hold for a long while; `/bin/sleep 3600` outlasts that
        // wait, so only the timeout ends it.
        let runner = ProcessCommandRunner(sleep: { _ in })

        await #expect(throws: CommandError.timedOut(executable: "sleep", after: .seconds(5))) {
            _ = try await runner.run(URL(fileURLWithPath: "/bin/sleep"), arguments: ["3600"], currentDirectory: nil, timeout: .seconds(5))
        }
    }

    @Test
    func aMissingExecutableIsALaunchFailure() async {
        let error = await #expect(throws: CommandError.self) {
            _ = try await ProcessCommandRunner().run(
                URL(fileURLWithPath: "/nonexistent/codesign"),
                arguments: [],
                currentDirectory: nil,
                timeout: .seconds(30)
            )
        }
        guard case .launchFailed(let executable, _) = error else {
            Issue.record("Expected a launch failure, got \(String(describing: error))")
            return
        }
        #expect(executable == "codesign")
    }

    @Test
    func aTimeoutReturnsWhileAGrandchildHoldsThePipes() async throws {
        // A wrapper that backgrounds its child instead of `exec`ing it. `terminate()` signals the whole process
        // group, so the child ignores SIGTERM to outlive the wrapper while holding the inherited pipes; it reports
        // its PID only once the trap is set.
        try await expectTimeoutReturns(script: #"/bin/sh -c 'trap "" TERM; exec 3<>"$1"; echo $$ >&3; exec /bin/sleep 3600' sh "$1" & wait"#)
    }

    @Test
    func aProcessIgnoringSIGTERMIsKilledAfterTheGracePeriod() async throws {
        try await expectTimeoutReturns(script: #"trap "" TERM; exec 3<>"$1"; echo $$ >&3; exec /bin/sleep 3600"#)
    }

    /// Runs `script` with a FIFO path as `$1`. The timeout fires only once the script has written a PID to it, so the
    /// interruption meets the state under test; the grace period then expires at once. The script's `/bin/sleep 3600`
    /// outlasts a long wait for a thread to run the timer on, as `anExpiredTimeoutThrows`'s does. The script opens the FIFO
    /// read-write (`exec 3<>`), which never waits for a reader: one opened for writing alone would, and a run cut short
    /// before the test read it left the shell, which ignores SIGTERM, blocked there for good.
    private func expectTimeoutReturns(script: String) async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let fifo = folder.url.appendingPathComponent("ready")
        #expect(mkfifo(fifo.path, 0o600) == 0)
        let gate = FIFOGate(fifo: fifo)
        let runner = ProcessCommandRunner(sleep: { _ in await gate.wait() })

        await #expect(throws: CommandError.timedOut(executable: "sh", after: .seconds(60))) {
            _ = try await runner.run(
                URL(fileURLWithPath: "/bin/sh"),
                arguments: ["-c", script, "sh", fifo.path],
                currentDirectory: nil,
                timeout: .seconds(60)
            )
        }
        if let pid = gate.pid {
            kill(pid, SIGKILL)
        }
    }
}

/// The first wait blocks until the script writes its PID to the FIFO; later waits return at once. It reads what's
/// there, not to the end: the script's sleep holds the FIFO open until it's killed.
private final class FIFOGate: Sendable {
    private let fifo: URL
    private let state = Mutex<(opened: Bool, pid: Int32?)>((false, nil))

    init(fifo: URL) {
        self.fifo = fifo
    }

    var pid: Int32? {
        state.withLock { $0.pid }
    }

    func wait() async {
        let isFirst = state.withLock { state in
            defer { state.opened = true }
            return !state.opened
        }
        guard isFirst else {
            return
        }
        let fifo = fifo
        // Opening a FIFO for reading blocks until the writer opens it, so read off the cooperative pool.
        let text = await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                let data = FileHandle(forReadingAtPath: fifo.path)?.availableData ?? Data()
                continuation.resume(returning: String(bytes: data, encoding: .utf8) ?? "")
            }
        }
        let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines))
        state.withLock { $0.pid = pid }
    }
}
