import CloudKit
import Foundation
import Testing

@testable import MarkneatKit

/// The check reads zones and records a batch at a time (`CloudKitServerCheck.batched`): CloudKit refuses an operation
/// naming more than it takes whole, so one operation naming every zone of a large library would be refused every time.
extension CloudKitServerCheckTests {
    /// The most items CloudKit takes in one operation today; it says the limit can change.
    private static let cloudKitLimit = 400

    /// Whether a fake read still fails, given the batches `asked` of it so far. It stops failing once asked more often
    /// than these tests' reads ask when they work, so a read that kept asking after an error ends and fails its test's
    /// count of what was asked, rather than hanging the run.
    private static func stillFails(_ asked: [Int]) -> Bool {
        asked.count < 20
    }

    /// Items are read in order, at most `limit` to a batch, each batch's result coming back in that order; nothing to
    /// read reads nothing. At either size the check reads at, records' (the default) or zones', more than CloudKit takes
    /// at once is read in operations it takes.
    @Test
    func itemsAreReadABatchAtATimeInOrder() async throws {
        var batches: [[Int]] = []
        let sums = try await CloudKitServerCheck.batched(Array(1...7), limit: 3) { batch in
            batches.append(batch)
            return batch.reduce(0, +)
        }
        #expect(batches == [[1, 2, 3], [4, 5, 6], [7]])
        #expect(sums == [6, 15, 7])

        let none = try await CloudKitServerCheck.batched([Int](), limit: 3) { batch in
            Issue.record("Nothing to read was read")
            return batch.count
        }
        #expect(none.isEmpty)

        let many = Array(0..<(Self.cloudKitLimit + 50))
        let records = try await CloudKitServerCheck.batched(many) { $0 }
        let zones = try await CloudKitServerCheck.batched(many, limit: CloudKitServerCheck.zoneBatchLimit) { $0 }
        for read in [records, zones] {
            #expect(read.allSatisfy { $0.count <= Self.cloudKitLimit })
            #expect(read.flatMap(\.self) == many)
        }
    }

    /// CloudKit's limit can't be known ahead, so a batch it refuses as too large is halved and read again, and the rest
    /// read at that size rather than refused again each time: every item is still read once, in order.
    @Test
    func aBatchRefusedAsTooLargeIsHalvedAndTheRestReadAtThatSize() async throws {
        var asked: [Int] = []
        let read = try await CloudKitServerCheck.batched(Array(0..<450), limit: 200) { batch in
            asked.append(batch.count)
            guard batch.count <= 60 || !Self.stillFails(asked) else {
                throw CKError(.limitExceeded)
            }
            return batch
        }
        #expect(asked == [200, 100] + Array(repeating: 50, count: 9))
        #expect(read.flatMap(\.self) == Array(0..<450))

        // What's halved is the batch refused, here smaller than the limit, and an odd one to its larger half, so the two
        // halves are all it takes.
        asked = []
        let odd = try await CloudKitServerCheck.batched(Array(0..<5), limit: 8) { batch in
            asked.append(batch.count)
            guard batch.count <= 3 || !Self.stillFails(asked) else {
                throw CKError(.limitExceeded)
            }
            return batch
        }
        #expect(asked == [5, 3, 2])
        #expect(odd == [[0, 1, 2], [3, 4]])
    }

    /// A batch refused after others were read costs none of them: they're neither read again nor dropped.
    @Test
    func aBatchRefusedAfterOthersWereReadKeepsThem() async throws {
        var asked: [Int] = []
        let read = try await CloudKitServerCheck.batched(Array(0..<10), limit: 4) { batch in
            asked.append(batch.count)
            guard batch.count <= 2 || batch[0] < 4 || !Self.stillFails(asked) else {
                throw CKError(.limitExceeded)
            }
            return batch
        }
        #expect(asked == [4, 4, 2, 2, 2])
        #expect(read == [[0, 1, 2, 3], [4, 5], [6, 7], [8, 9]])
    }

    /// One item refused alone can't be halved, so the read fails with CloudKit's error rather than asking forever; any
    /// other failure fails it at once, as it's the operation's own.
    @Test
    func anItemRefusedAloneFailsTheReadAsDoesAnyOtherError() async {
        var asked: [Int] = []
        let refused = await #expect(throws: CKError.self) {
            _ = try await CloudKitServerCheck.batched(Array(0..<5), limit: 4) { batch -> Int in
                asked.append(batch.count)
                guard !Self.stillFails(asked) else {
                    throw CKError(.limitExceeded)
                }
                return batch.count
            }
        }
        #expect(refused?.code == .limitExceeded)
        #expect(asked == [4, 2, 1])

        asked = []
        let failed = await #expect(throws: CKError.self) {
            _ = try await CloudKitServerCheck.batched(Array(0..<5), limit: 2) { batch -> Int in
                asked.append(batch.count)
                guard asked.count < 2 || !Self.stillFails(asked) else {
                    throw CKError(.networkFailure)
                }
                return batch.count
            }
        }
        #expect(failed?.code == .networkFailure)
        #expect(asked == [2, 2], "Neither halved nor read on")
    }
}
