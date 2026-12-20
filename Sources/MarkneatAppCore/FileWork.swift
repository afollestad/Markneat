import Foundation

package enum FileWork {
    /// Runs `work` off the main actor: coordination can wait on other processes, and copies take their time.
    @concurrent
    package static func offMain<Result: Sendable>(_ work: @Sendable () throws -> Result) async throws -> Result {
        try work()
    }

    /// Runs `work`, which reads many of the workspace's notes, on a dispatch queue rather than as a task: a read stuck on
    /// a slow volume holds its thread, and Swift's shared ones are few (`Sources/MarkneatKit/AGENTS.md`).
    package static func onQueue<Result: Sendable>(_ work: @escaping @Sendable () -> Result) async -> Result {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: work())
            }
        }
    }

    /// `onQueue`, for `work` that throws.
    package static func onQueue<Result: Sendable>(_ work: @escaping @Sendable () throws -> Result) async throws -> Result {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Swift.Result { try work() })
            }
        }
    }
}
