import Foundation
@testable import MarkneatAppCore
import Testing

@MainActor
struct FileWorkTests {
    /// Swift has one shared thread per processor, so this many waits held on them would leave none to end a wait.
    @Test(arguments: [false, true])
    func waitingHoldsNoSharedThread(throwing: Bool) async throws {
        let count = ProcessInfo.processInfo.activeProcessorCount
        let end = DispatchSemaphore(value: 0)
        let wait: @Sendable () -> DispatchTimeoutResult = { end.wait(timeout: .now() + 30) }
        let throwingWait: @Sendable () throws -> DispatchTimeoutResult = wait
        let waits = (0..<count).map { _ in
            Task.detached { throwing ? try await FileWork.onQueue(throwingWait) : await FileWork.onQueue(wait) }
        }
        Task.detached {
            for _ in 0..<count {
                end.signal()
            }
        }
        for wait in waits {
            #expect(try await wait.value == .success)
        }
    }
}
