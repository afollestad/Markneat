import Foundation
import Testing

@testable import MarkneatKit

/// Names APFS takes for one that lowercasing doesn't, as a Greek word ending in a sigma and the same in capitals.
extension WorkspaceSyncTests {
    nonisolated private static let alike = [["οδός", "ΟΔΌΣ"], ["Straße", "Strasse"]]

    /// Whether nothing goes out any more, some syncs on.
    private func hasSettled() async -> Bool {
        for _ in 0..<3 {
            await syncBoth()
        }
        let sequence = cloud.sequence
        await syncBoth()
        return cloud.sequence == sequence
    }

    @Test(arguments: alike, [false, true])
    func foldersOfAlikeNamesMadeApartSettleAsOne(names: [String], renamed: Bool) async throws {
        try macA.write("a\n", renamed ? "one/a.md" : names[0] + "/a.md")
        if renamed {
            try macB.write("b\n", "two/b.md")
            await syncBoth()
            try macA.move("one", to: names[0])
            try macB.move("two", to: names[1])
        } else {
            try macB.write("b\n", names[1] + "/b.md")
        }

        #expect(await hasSettled())
        #expect(macA.files() == macB.files())
        #expect(Set(macA.files().values).isSuperset(of: ["a\n", "b\n"]))
    }

    @Test(arguments: alike)
    func notesGivenAlikeNamesApartSettleBesideEachOther(names: [String]) async throws {
        try macA.write("x\n", "x.md")
        try macA.write("y\n", "y.md")
        await syncBoth()
        try macA.move("x.md", to: names[0] + ".md")
        try macB.move("y.md", to: names[1] + ".md")

        #expect(await hasSettled())
        #expect(macA.files() == macB.files())
        #expect(Set(macA.files().values).isSuperset(of: ["x\n", "y\n"]))
    }
}
