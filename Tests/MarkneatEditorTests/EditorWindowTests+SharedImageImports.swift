import AppKit
import MarkneatEditorCore
import MarkneatKit
import MarkneatTestSupport
import Synchronization
import Testing

@testable import MarkneatEditor

/// Images brought into a note another person shares with this account go into its share (`AssetClaim`), in both views.
extension EditorWindowTests {
    @Test
    func imagesBroughtIntoASharedNoteAreClaimedAndOnlyItsOwnArePointedAt() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let png = try Self.png(width: 4, height: 4)
        let mine = folder.url.appendingPathComponent("mine.png")
        let kept = folder.url.appendingPathComponent("kept.png")
        try png.write(to: mine)
        try png.write(to: kept)
        let claim = ShareClaim(members: ["kept.png"])
        let editing = Editing("Before after.\n")
        defer { editing.close() }
        editing.list.engine.setImageSource(directory: folder.url, allowsRemote: false)
        editing.controller.assetClaim = { claim }
        editing.place(0, 7)

        #expect(await Self.wentIn([.file(mine), .file(kept)], in: editing) == true)
        #expect(editing.markdown.contains("![mine](assets/mine-x1.png)"))
        #expect(editing.markdown.contains("![kept](kept.png)"))
        #expect(claim.claimed == ["mine-x1.png"])
        // A file under the note's folder but not in its share is copied, so a drop holds a clone of it.
        let dropped = folder.url.appendingPathComponent("dropped.png")
        try png.write(to: dropped)
        let task = try #require(editing.list.engine.insertDropped([.file(dropped)]))
        try FileManager.default.removeItem(at: dropped)
        #expect(await task.value)
        #expect(editing.markdown.contains("![dropped](assets/dropped-x1.png)"))

        let controller = SourceEditorController()
        controller.load("Before after.\n")
        controller.assetClaim = { claim }
        let host = Self.host(controller, imageDirectory: folder.url)
        defer { host.close() }
        let view = try #require(controller.textView)
        view.setSelectedRange(NSRange(location: 7, length: 0))
        #expect(await view.insertImages([.file(mine)])?.value == true)
        #expect(view.string.contains("![mine](assets/mine-x1-2.png)"))
        #expect(claim.claimed == ["mine-x1.png", "dropped-x1.png", "mine-x1-2.png"])
    }
}

/// A share holding `members`, by name, which records the copies claimed for it.
private final class ShareClaim: AssetClaim {
    let members: Set<String>
    private let recorded = Mutex<[String]>([])

    init(members: Set<String>) {
        self.members = members
    }

    var claimed: [String] {
        recorded.withLock(\.self)
    }

    func holds(_ file: URL) -> Bool {
        members.contains(file.lastPathComponent)
    }

    func nameSuffix() -> String? {
        "x1"
    }

    func reserves(_ file: URL) -> Bool {
        false
    }

    func claim(_ file: URL) {
        recorded.withLock { $0.append(file.lastPathComponent) }
    }

    func settle(_ file: URL) {}
}
