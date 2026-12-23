import Foundation
import Synchronization

/// Decoded images by key, the least recently used let go of past a limit; an image the cache let go of that something
/// else still holds (a print laying out every image of a document at once) is still found, by a weak reference.
///
/// Not an `NSCache`: while memory is critically short, one keeps nothing put in it, so no image would show.
nonisolated final class DecodedImages: Sendable {
    private let cache: Mutex<ImageCache>
    private let held = Mutex(NSMapTable<NSString, PlatformImage>(keyOptions: .copyIn, valueOptions: .weakMemory))
    /// Images whose files went since they loaded (`retire(_:)`), oldest first, `goneLimit` bytes at most. Kept apart from
    /// the cache, which `empty()` empties alone: nothing can load these again.
    private let gone = Mutex<[(key: String, box: ImageBox)]>([])
    private static let goneLimit = 64 * 1_024 * 1_024

    init(limit: Int = 256 * 1_024 * 1_024) {
        cache = Mutex(ImageCache(limit: limit))
    }

    func image(for key: String) -> PlatformImage? {
        cache.withLock { $0.use(key)?.image } ?? held.withLock { $0.object(forKey: key as NSString) }
    }

    func insert(_ decoded: DecodedImage, for key: String) {
        cache.withLock { $0.insert(ImageBox(image: decoded.image, bytes: decoded.bytes), for: key) }
        held.withLock { $0.setObject(decoded.image, forKey: key as NSString) }
        gone.withLock { $0.removeAll { $0.key == key } }
    }

    func remove(_ key: String) {
        evict(key)
        held.withLock { $0.removeObject(forKey: key as NSString) }
        gone.withLock { $0.removeAll { $0.key == key } }
    }

    /// Takes `key`'s image out of the cache, keeping it among the gone (`goneImage(for:)`), the oldest of which go to
    /// make room.
    func retire(_ key: String) {
        let box = cache.withLock { $0.remove(key) }
        remove(key)
        guard let box, box.bytes <= Self.goneLimit else {
            return
        }
        gone.withLock { gone in
            gone.append((key, box))
            var total = gone.reduce(0) { $0 + $1.box.bytes }
            while total > Self.goneLimit {
                total -= gone.removeFirst().box.bytes
            }
        }
    }

    func goneImage(for key: String) -> PlatformImage? {
        gone.withLock { gone in gone.last { $0.key == key }?.box.image }
    }

    func evict(_ key: String) {
        _ = cache.withLock { $0.remove(key) }
    }

    func empty() {
        cache.withLock { $0.removeAll() }
    }

    func emptyGone() {
        gone.withLock { $0.removeAll() }
    }
}

/// A decoded image and what it costs to keep.
nonisolated package struct DecodedImage: @unchecked Sendable {
    /// Immutable once made; drawn only on the main actor.
    package let image: PlatformImage
    package let size: CGSize
    package let bytes: Int
    /// The longest side in pixels it was decoded for, when that's smaller than the image's
    /// (`ImageDecoder.decode(_:side:fit:)`); `nil` at its own size, or a vector image's, which draws sharp at any.
    package var pixels: Int?
}

private nonisolated struct ImageCache {
    private struct Slot {
        let box: ImageBox
        let cost: Int
        var lastUse: Int
    }

    private let limit: Int
    private var slots: [String: Slot] = [:]
    private var total = 0
    private var uses = 0

    init(limit: Int) {
        self.limit = limit
    }

    mutating func use(_ key: String) -> ImageBox? {
        uses += 1
        slots[key]?.lastUse = uses
        return slots[key]?.box
    }

    mutating func insert(_ box: ImageBox, for key: String) {
        remove(key)
        // Capped, so the image just put in always fits.
        let cost = min(box.bytes, limit / 4)
        uses += 1
        slots[key] = Slot(box: box, cost: cost, lastUse: uses)
        total += cost
        while total > limit, let oldest = slots.min(by: { $0.value.lastUse < $1.value.lastUse }) {
            remove(oldest.key)
        }
    }

    @discardableResult
    mutating func remove(_ key: String) -> ImageBox? {
        guard let slot = slots.removeValue(forKey: key) else {
            return nil
        }
        total -= slot.cost
        return slot.box
    }

    mutating func removeAll() {
        slots = [:]
        total = 0
    }
}

/// Immutable, as `DecodedImage` is.
private nonisolated final class ImageBox: @unchecked Sendable {
    let image: PlatformImage
    let bytes: Int

    init(image: PlatformImage, bytes: Int) {
        self.image = image
        self.bytes = bytes
    }
}
