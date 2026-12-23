import Foundation
import Testing

@testable import MarkneatEditorCore

/// What the image cache lets go of, and when. An image the test holds would still be found (`DecodedImages`' weak
/// references), so none is held but where that's the point.
@MainActor
struct DecodedImagesTests {
    private func insert(_ keys: String..., bytes: Int = 1, in images: DecodedImages) {
        for key in keys {
            autoreleasepool {
                images.insert(DecodedImage(image: PlatformImage(), size: .zero, bytes: bytes), for: key)
            }
        }
    }

    private func kept(_ keys: String..., in images: DecodedImages) -> [String] {
        keys.filter { key in autoreleasepool { images.image(for: key) != nil } }
    }

    @Test
    func theLeastRecentlyUsedGoesFirst() {
        let images = DecodedImages(limit: 8)
        insert("a", "b", "c", "d", bytes: 2, in: images)
        #expect(kept("a", in: images) == ["a"])
        insert("e", bytes: 2, in: images)
        #expect(kept("a", "b", "c", "d", "e", in: images) == ["a", "c", "d", "e"])
    }

    @Test
    func replacingOrRemovingAnImageFreesItsRoom() {
        let images = DecodedImages(limit: 8)
        insert("a", "b", "c", "c", "c", bytes: 2, in: images)
        images.remove("b")
        insert("d", "e", bytes: 2, in: images)
        #expect(kept("a", "b", "c", "d", "e", in: images) == ["a", "c", "d", "e"])
    }

    @Test
    func anImageLargerThanTheLimitStaysBesideOthers() {
        let images = DecodedImages(limit: 8)
        insert("small", in: images)
        insert("large", bytes: 100, in: images)
        #expect(kept("small", "large", in: images) == ["small", "large"])
    }

    @Test
    func emptyingFreesRoomAndKeepsImagesWhoseFilesWent() {
        let images = DecodedImages(limit: 8)
        insert("gone", "a", "b", "c", bytes: 2, in: images)
        autoreleasepool { images.retire("gone") }
        images.empty()
        #expect(kept("gone", "a", "b", "c", in: images).isEmpty)
        #expect(images.goneImage(for: "gone") != nil)
        insert("e", "f", bytes: 2, in: images)
        #expect(kept("e", "f", in: images) == ["e", "f"])
    }

    @Test
    func aMemoryWarningLetsGoOnlyOfImagesWhoseFilesWent() {
        let store = ImageStore()
        insert("shown", "gone", in: store.images)
        autoreleasepool { store.images.retire("gone") }
        store.memoryRanShort(.warning)
        #expect(kept("shown", in: store.images) == ["shown"])
        #expect(store.goneImage(for: "gone") == nil)
        store.memoryRanShort(.critical)
        #expect(kept("shown", in: store.images).isEmpty)
    }

    @Test
    func anImageSomethingElseHoldsIsStillFound() {
        let images = DecodedImages()
        let held = PlatformImage()
        images.insert(DecodedImage(image: held, size: .zero, bytes: 1), for: "held")
        images.empty()
        #expect(images.image(for: "held") === held)
    }
}
