import Foundation

package enum FileWork {
    /// Runs `work` off the main actor on a dispatch queue, never as a task: file coordination, and reads on a slow volume,
    /// block their thread, and Swift's shared ones are few. With all of them blocked, macOS may never deliver the file
    /// presenter callbacks a coordination waits on, which freezes the app.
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
