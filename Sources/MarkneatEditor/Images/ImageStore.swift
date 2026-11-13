import AppKit
import MarkneatKit
import Synchronization

/// The images rendered views show, by `ImageReference.key`, shared by every window so each loads once.
///
/// Layout reads an image's natural size on any thread (`ImageCell` asks while the measurer lays a block out off the main
/// actor); drawing reads the decoded image on the main actor. Sizes are kept for good, but decoded images live in a cache
/// that lets them go under memory pressure, after which drawing one loads it again. When a load finishes, `didLoad` is
/// posted on the main actor, and lists lay out again the blocks that show it (`BlockListView+Images.swift`).
nonisolated public final class ImageStore: Sendable {
    public static let shared = ImageStore()
    /// Posted on the main actor with the loaded image's key under `keyInfo`, whether it loaded or failed.
    static let didLoad = Notification.Name("MarkneatImageStoreDidLoad")
    static let keyInfo = "key"

    /// What's known of one image.
    struct Entry: Sendable {
        /// In points, one per pixel, as a browser shows an image without a size of its own.
        var size: CGSize?
        var isLoading = false
        var failed = false
        /// Whether its header was read for its size (`naturalSize(of:)`), found or not.
        var isProbed = false
        /// Whether it has loaded, so a load now is the cache having let it go.
        var hasLoaded = false
        /// Loads since a block showing it was last shown afresh. A cache too small for the images on screen (or under
        /// memory pressure) lets each go as another arrives, and drawing would load them in turn forever.
        var reloads = 0
    }

    /// Loads of one image while the same blocks show it, past which it waits for one to be shown afresh.
    static let maxReloads = 3

    private let entries = Mutex<[String: Entry]>([:])
    private let images = DecodedImages()

    init() {}

    func entry(for key: String) -> Entry? {
        entries.withLock { $0[key] }
    }

    /// The image's size, read from its header the first time it's asked for when it isn't loaded yet, so a block is
    /// measured at its image's size before it shows: an image that grew as it loaded on screen would push everything
    /// below it. Any thread; web images, and files iCloud hasn't downloaded, wait for their load instead.
    func naturalSize(of reference: ImageReference) -> CGSize? {
        let key = reference.key
        if let entry = entries.withLock({ $0[key] }), entry.size != nil || entry.isProbed || entry.failed {
            return entry.size
        }
        let probed = ImageDecoder.probeSize(reference)
        return entries.withLock { entries in
            var entry = entries[key] ?? Entry()
            entry.isProbed = true
            if entry.size == nil {
                entry.size = probed
            }
            entries[key] = entry
            return entry.size
        }
    }

    /// Forgets what's known of `key`'s image (a failed load above all) after a file was just written there.
    func forget(_ key: String) {
        entries.withLock { _ = $0.removeValue(forKey: key) }
        images.remove(key)
    }

    /// The decoded image, while the cache holds it.
    func image(for key: String) -> NSImage? {
        images.image(for: key)
    }

    /// Starts loading `reference`, unless it's loading, failed, or loaded and still cached. `afresh` is a block showing
    /// it being shown anew (mounted), which lets an image the cache let go of load again.
    func load(_ reference: ImageReference, afresh: Bool = false) {
        let key = reference.key
        let starts = entries.withLock { entries in
            var entry = entries[key] ?? Entry()
            if afresh, entry.reloads > 0 {
                // Kept even when this load doesn't start (the image is cached, or loading), for the next one.
                entry.reloads = 0
                entries[key] = entry
            }
            guard !entry.isLoading, !entry.failed else {
                return false
            }
            if entry.hasLoaded {
                guard images.image(for: key) == nil, entry.reloads < Self.maxReloads else {
                    return false
                }
                entry.reloads += 1
            }
            entry.isLoading = true
            entries[key] = entry
            return true
        }
        guard starts else {
            return
        }
        Task.detached(priority: .utility) { [self] in
            let decoded = await ImageDecoder.decode(reference)
            finish(key, decoded)
        }
    }

    /// Loads `reference` now, unless it's cached or failed for good, returning once it has: a printed page draws its
    /// images whether anyone scrolled to them or not.
    func loadNow(_ reference: ImageReference) async {
        let key = reference.key
        guard entry(for: key)?.failed != true, images.image(for: key) == nil else {
            return
        }
        let decoded = await ImageDecoder.decode(reference)
        // A download cut short by cancelling isn't a failure: recorded as one, the image would never load again.
        guard decoded != nil || !Task.isCancelled else {
            return
        }
        finish(key, decoded)
    }

    /// Records a load's result and tells the lists; a test's way to load an image without waiting on one.
    func finish(_ key: String, _ decoded: DecodedImage?) {
        entries.withLock { entries in
            var entry = entries[key] ?? Entry()
            entry.isLoading = false
            if let decoded {
                entry.size = decoded.size
                entry.hasLoaded = true
                images.insert(decoded, for: key)
            } else {
                // For good, or drawing would ask again forever; a size its header gave keeps the space it takes.
                entry.failed = true
            }
            entries[key] = entry
        }
        Task { @MainActor in
            NotificationCenter.default.post(name: Self.didLoad, object: self, userInfo: [Self.keyInfo: key])
        }
    }
}

/// A decoded image and what it costs to keep.
nonisolated struct DecodedImage: @unchecked Sendable {
    /// Immutable once made; drawn only on the main actor.
    let image: NSImage
    let size: CGSize
    let bytes: Int
}

/// Decoded images by key, which macOS may empty under memory pressure. `@unchecked`: `NSCache` is thread-safe.
private nonisolated final class DecodedImages: @unchecked Sendable {
    private let cache: NSCache<NSString, ImageBox> = {
        let cache = NSCache<NSString, ImageBox>()
        cache.totalCostLimit = 256 * 1_024 * 1_024
        return cache
    }()

    func image(for key: String) -> NSImage? {
        cache.object(forKey: key as NSString)?.image
    }

    func insert(_ decoded: DecodedImage, for key: String) {
        // An object costing more than the limit is let go of as soon as it's put in.
        cache.setObject(ImageBox(image: decoded.image), forKey: key as NSString, cost: min(decoded.bytes, cache.totalCostLimit / 4))
    }

    func remove(_ key: String) {
        cache.removeObject(forKey: key as NSString)
    }
}

private nonisolated final class ImageBox {
    let image: NSImage

    init(image: NSImage) {
        self.image = image
    }
}
