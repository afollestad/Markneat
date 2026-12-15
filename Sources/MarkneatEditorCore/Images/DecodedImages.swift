import Foundation
import Synchronization

/// Decoded images by key, which macOS may empty under memory pressure; an image the cache let go of that something else
/// still holds (a print laying out every image of a document at once) is still found, by a weak reference.
/// `@unchecked`: `NSCache` is thread-safe, and the weak table is read and written under its lock.
nonisolated final class DecodedImages: @unchecked Sendable {
    private let cache: NSCache<NSString, ImageBox> = {
        let cache = NSCache<NSString, ImageBox>()
        cache.totalCostLimit = 256 * 1_024 * 1_024
        return cache
    }()
    private let held = Mutex(NSMapTable<NSString, PlatformImage>(keyOptions: .copyIn, valueOptions: .weakMemory))
    /// Images whose files went since they loaded (`retire(_:)`), oldest first, `goneLimit` bytes at most. Not an
    /// `NSCache`: iOS empties those as the app goes to the background, and nothing can load these again.
    private let gone = Mutex<[(key: String, box: ImageBox)]>([])
    private static let goneLimit = 64 * 1_024 * 1_024
    /// Empties `gone` when memory runs short, which the cache lets go of on its own.
    private let pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .global(qos: .utility))

    init() {
        pressure.setEventHandler { [weak self] in
            self?.gone.withLock { $0.removeAll() }
        }
        pressure.activate()
    }

    deinit {
        pressure.cancel()
    }

    func image(for key: String) -> PlatformImage? {
        cache.object(forKey: key as NSString)?.image ?? held.withLock { $0.object(forKey: key as NSString) }
    }

    func insert(_ decoded: DecodedImage, for key: String) {
        // An object costing more than the limit is let go of as soon as it's put in.
        let cost = min(decoded.bytes, cache.totalCostLimit / 4)
        cache.setObject(ImageBox(image: decoded.image, bytes: decoded.bytes), forKey: key as NSString, cost: cost)
        held.withLock { $0.setObject(decoded.image, forKey: key as NSString) }
        gone.withLock { $0.removeAll { $0.key == key } }
    }

    func remove(_ key: String) {
        cache.removeObject(forKey: key as NSString)
        held.withLock { $0.removeObject(forKey: key as NSString) }
        gone.withLock { $0.removeAll { $0.key == key } }
    }

    /// Takes `key`'s image out of the cache, keeping it among the gone (`goneImage(for:)`), the oldest of which go to
    /// make room.
    func retire(_ key: String) {
        let box = cache.object(forKey: key as NSString)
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
        cache.removeObject(forKey: key as NSString)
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
