import Foundation
import Testing

@testable import MarkneatKit

struct TaskProgressTests {
    private func tasks(_ text: String) -> TaskProgress {
        TaskProgress(counting: MarkdownParser.parse(SourceBuffer(bytes: Array(text.utf8))))
    }

    @Test
    func everyTaskItemCountsOnceNestedOnesToo() {
        #expect(tasks("- [x] Milk\n- [ ] Eggs\n  - [x] Brown\n- Plain\n") == TaskProgress(done: 2, total: 3))
        #expect(tasks("1. [x] One\n2. [ ] Two\n") == TaskProgress(done: 1, total: 2))
        #expect(tasks("- [ ] Plan\n\n  More about it.\n\n  - [x] Step\n\n  After the step.\n") == TaskProgress(done: 1, total: 2))
        #expect(tasks("- [X] Done\n- [x] Also\n") == TaskProgress(done: 2, total: 2))
    }

    @Test
    func aNoteWithoutTaskItemsHasNone() {
        #expect(tasks("Text.\n\n- A bullet\n\n[ ] Not a task\n") == .none)
        #expect(tasks("") == .none)
    }

    @Test
    func anOpenNoteLongerThanASummaryReadsHasNone() async {
        let item = "- [x] A finished task\n"
        let text = String(repeating: item, count: SummaryInput.readLimit / item.utf8.count + 1)
        let document = MarkdownParser.parse(SourceBuffer(bytes: Array(text.utf8)))
        #expect(await TaskProgress.ofOpenDocument(document) == .none)
        #expect(await TaskProgress.ofOpenDocument(MarkdownParser.parse(SourceBuffer(bytes: Array(item.utf8)))) == TaskProgress(done: 1, total: 1))
    }
}
