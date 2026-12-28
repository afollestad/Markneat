import MarkneatKit
import MarkneatTestSupport
import SwiftUI
import Testing
import UIKit

@testable import MarkneatAppCore
@testable import MarkneatMobile
@testable import MarkneatUI

extension SnapshotTests {
    @Test func wordCountAtTheLargestTextSize() async throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let model = try await openLongNote(in: profile)
        let pane = FilePane(model: model) { _, _ in Color.clear } rendered: { _, _ in Color.clear }

        // The second is too narrow for the count at its full size.
        try assertMobileSnapshot(
            VStack(spacing: 40) {
                pane
                pane.frame(width: 240)
            },
            contentSize: .accessibilityExtraExtraExtraLarge
        )
        await model.deactivate()
    }

    @Test func shareStatusAtTheLargestTextSize() throws {
        let status = NoteShareStatus(side: .sharing(count: 2), people: [], byLink: false, linkCanEdit: false, edits: [], now: .distantPast)

        try assertMobileSnapshot(
            BottomBar {
                NoteShareStatusLabel(status: status)
                Spacer(minLength: 0)
            },
            contentSize: .accessibilityExtraExtraExtraLarge
        )
    }

    @Test(arguments: DynamicTypeSize.allCases)
    func bottomBarsHoldTheirTextAtOneHeight(textSize: DynamicTypeSize) async throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let model = try await openLongNote(in: profile)
        let document = try #require(model.document)
        let session = try #require(document.session)
        // Too narrow for the count at the largest sizes, as an iPhone is for a selection's ("1,234 of 12,345 words").
        let width: CGFloat = 240
        func size(of view: some View) -> CGSize {
            UIHostingController(rootView: view.dynamicTypeSize(textSize)).sizeThatFits(in: CGSize(width: width, height: 1000))
        }

        let bar = size(of: DocumentStatusBar(model: model, document: document, session: session, showsSource: false))

        #expect(bar.width <= width)
        #expect(bar.height == size(of: BottomBar {}).height)
        #expect(bar.height >= size(of: VStack(spacing: 0) { Divider(); Text("1").font(.caption) }).height)
        await model.deactivate()
    }

    @Test func bannersShowTheirWholeMessageAndSeparateButtons() throws {
        try assertMobileSnapshot(
            VStack(spacing: 0) {
                DocumentBanner(systemImage: "doc.on.doc", tint: .orange, message: DocumentBanners.message(forCopies: 1)) {
                    Button("Show Copy") {}
                    Button("Dismiss") {}
                }
                DocumentBanner(
                    systemImage: "arrow.triangle.2.circlepath",
                    tint: .orange,
                    message: "This file changed on disk while you were editing it."
                ) {
                    Button("Keep My Version") {}
                    Button("Use Version on Disk") {}
                }
                DocumentBanner(systemImage: "lock", tint: .secondary, message: "Read-only: you don't have permission to change this file.") {
                    EmptyView()
                }
            }
        )
    }

    @Test func theBottomBarsDividerReachesTheScreensSides() throws {
        try expectDividerToReachTheSides(of: BottomBar {})
    }

    @Test func aBannersDividerReachesTheScreensSides() throws {
        // No message: its text would be darker than the line.
        try expectDividerToReachTheSides(of: DocumentBanner(systemImage: "lock", tint: .secondary, message: "") { EmptyView() })
    }

    /// Reads pixels because a snapshot's allowance is more than the line's ends.
    private func expectDividerToReachTheSides(of bar: some View, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 300, height: 100)
        window.overrideUserInterfaceStyle = .light
        // Inset as a landscape iPhone insets its sides.
        window.rootViewController = UIHostingController(rootView: bar.safeAreaPadding(.horizontal, 60))
        window.isHidden = false
        defer { window.isHidden = true }
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }

        let middle = try darkestGray(in: image, column: 150)
        // A blank render is 0.
        #expect((100..<230).contains(middle), sourceLocation: sourceLocation)
        for side in [5, 295] {
            #expect(try abs(darkestGray(in: image, column: side) - middle) < 10, sourceLocation: sourceLocation)
        }
    }

    /// The darkest gray, 0 to 255, down `image` at `column` points across.
    private func darkestGray(in image: UIImage, column: Int) throws -> Int {
        let source = try #require(image.cgImage)
        let context = try #require(CGContext(
            data: nil, width: 1, height: source.height, bitsPerComponent: 8, bytesPerRow: 1,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        ))
        context.draw(source, in: CGRect(x: -column * Int(image.scale), y: 0, width: source.width, height: source.height))
        let grays = UnsafeRawBufferPointer(start: context.data, count: source.height)
        return Int(try #require(grays.min()))
    }

    private func openLongNote(in profile: AppStorageProfile) async throws -> WorkspaceWindowModel {
        let mobile = MobileServices(profile: profile, summarizer: UnavailableSummarizer())
        let workspace = mobile.services.workspaces.lastUsedID
        let root = try #require(mobile.services.workspaces.directory(for: workspace))
        try Data(String(repeating: "word ", count: 12345).utf8).write(to: root.appendingPathComponent("Note.md"))
        let model = WorkspaceWindowModel(workspace: .internal(workspace), services: mobile.services, editor: mobile.editor)
        await model.activate()?.value
        model.select("Note.md")
        try await waitUntil { model.document?.session?.phase == .ready }
        return model
    }
}
