import Foundation
import Observation

/// A folder of its own for one test, removed by `cleanUp()`.
public struct TemporaryFolder {
    public let url: URL

    public init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("MarkneatKitTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    public func cleanUp() {
        try? FileManager.default.removeItem(at: url)
    }

    @discardableResult
    public func write(_ text: String, to path: String) throws -> URL {
        let file = url.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
        return file
    }

    public func folder(_ path: String) throws -> URL {
        let folder = url.appendingPathComponent(path, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
}

public struct WaitTimedOut: Error {}

/// Waits for an observable `condition` to hold, failing after `timeout`. For changes that arrive asynchronously, such
/// as a file presenter's notifications; the timeout only bounds a broken test. A full parallel run can keep the main
/// actor and file coordination's relay busy for tens of seconds. A condition whose change isn't observed passes only at
/// the timeout, slowly and with no failure.
@MainActor
public func waitUntil(timeout: Duration = .seconds(30), _ condition: @escaping @MainActor @Sendable () -> Bool) async throws {
    if condition() {
        return
    }
    let observation = Task { @MainActor in
        for await met in Observations({ @MainActor in condition() }) where met {
            return true
        }
        return false
    }
    let timer = Task {
        try await Task.sleep(for: timeout)
        observation.cancel()
    }
    let met = await observation.value
    timer.cancel()
    // On a busy main actor the timer can run between a change and the observation's next pass.
    if !met, !condition() {
        throw WaitTimedOut()
    }
}

/// `waitUntil` for a condition that isn't observable: what's in a file, a window's sheet.
public func poll(_ condition: () -> Bool) async throws {
    let start = ContinuousClock.now
    while !condition() {
        guard ContinuousClock.now - start < .seconds(30) else {
            throw WaitTimedOut()
        }
        try await Task.sleep(for: .milliseconds(10))
    }
}

/// Reads a file as UTF-8 text.
public func contents(of url: URL) throws -> String {
    try String(contentsOf: url, encoding: .utf8)
}

/// Writes `text` through a coordinator of its own, as another app that coordinates (TextEdit, iCloud Drive) would; file
/// presenters hear of it.
public func coordinatedWrite(_ text: String, to url: URL) throws {
    var coordinationError: NSError?
    var writeError: (any Error)?
    NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError) { target in
        do {
            try Data(text.utf8).write(to: target)
        } catch {
            writeError = error
        }
    }
    if let error = coordinationError ?? writeError {
        throw error
    }
}
