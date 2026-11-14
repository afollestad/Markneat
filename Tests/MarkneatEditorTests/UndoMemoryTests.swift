import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor

/// Undo's hold on earlier versions of the file (`UndoMemory`): past its budget, the oldest steps go.
@MainActor
struct UndoMemoryTests {
    /// A version of a file of about `bytes` bytes, on a buffer of its own, as each save makes.
    private func version(_ bytes: Int) -> MarkdownDocument {
        MarkdownParser.parse(SourceBuffer(String(repeating: "x", count: bytes)))
    }

    /// Registers a step keeping `document` as `EditHistory` does: a group of its own, whose closure holds its token.
    private func register(_ document: MarkdownDocument, in manager: UndoManager, memory: UndoMemory, undone: @escaping () -> Void = {}) {
        manager.beginUndoGrouping()
        let step = memory.step(keeping: document, onRedoStack: false)
        manager.registerUndo(withTarget: step) { [step] _ in
            withExtendedLifetime(step) { undone() }
        }
        manager.endUndoGrouping()
    }

    private func manager() -> UndoManager {
        let manager = UndoManager()
        manager.groupsByEvent = false
        return manager
    }

    @Test
    func theOldestVersionsGoOncePastTheBudget() {
        let manager = manager()
        let memory = UndoMemory(budget: 25_000)
        let versions = (0..<4).map { _ in version(10_000) }
        var undone: [Int] = []
        for (index, document) in versions.enumerated() {
            // Two steps per version, as two runs of typing between saves make.
            register(document, in: manager, memory: memory) { undone.append(index) }
            register(document, in: manager, memory: memory) { undone.append(index) }
        }
        // The current version is the last one's, which costs nothing more; the three before cost 30,000.
        memory.trim(manager, current: versions[3])
        while manager.canUndo {
            manager.undo()
        }
        #expect(undone == [3, 3, 2, 2, 1, 1])
    }

    @Test
    func theLatestEarlierVersionStaysHoweverLarge() {
        let manager = manager()
        let memory = UndoMemory(budget: 1_000)
        let earlier = version(10_000)
        let current = version(10_000)
        var undone = 0
        register(earlier, in: manager, memory: memory) { undone += 1 }
        register(current, in: manager, memory: memory) { undone += 1 }
        memory.trim(manager, current: current)
        while manager.canUndo {
            manager.undo()
        }
        #expect(undone == 2)
    }

    @Test
    func stepsWithinTheBudgetAllStay() {
        let manager = manager()
        let memory = UndoMemory(budget: 100_000)
        let versions = (0..<3).map { _ in version(10_000) }
        var undone = 0
        for document in versions {
            register(document, in: manager, memory: memory) { undone += 1 }
        }
        memory.trim(manager, current: versions[2])
        while manager.canUndo {
            manager.undo()
        }
        #expect(undone == 3)
    }
}
