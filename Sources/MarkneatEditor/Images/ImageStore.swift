import AppKit
import MarkneatKit
import Synchronization

/// The images rendered views show, by `ImageReference.key`, shared by every window so each loads once.
///
/// Layout reads an image's natural size on any thread (`ImageCell` asks while the measurer lays a block out off the main
/// actor); drawing reads the decoded image on the main actor. Sizes are kept for good, but decoded images live in a cache
/// that lets them go under memory pressure, after which drawing one loads it again, unless something still holds it (a
/// print, `loadNow(_:)`). When a load finishes, `didLoad` is posted on the main actor, and lists lay out again the blocks
/// that show it (`BlockListView+Images.swift`). One load of an image runs at a time, which everyone asking for it shares.
///
/// Nothing is final: a block shown afresh checks its file's image against the file (`FileStamp.of(_:)`), loading it again
/// once it was edited, added after a load found nothing, or deleted, and tries a web image whose server couldn't be
/// reached again after `remoteRetryDelay`. A print (`loadNow(_:)`) tries a file's image that failed again, and a web
/// image as a block shown afresh would, then cuts its pages around a `snapshot(of:)` of them, which nothing changes.
nonisolated public final class ImageStore: Sendable {
    public static let shared = ImageStore()
    /// Posted on the main actor with the loaded image's key under `keyInfo`, whether it loaded or failed.
    static let didLoad = Notification.Name("MarkneatImageStoreDidLoad")
    static let keyInfo = "key"

    /// What's known of one image.
    struct Entry: Sendable {
        /// In points, one per pixel, as a browser shows an image without a size of its own.
        var size: CGSize?
        /// The load under way, which `loadNow(_:)` waits on rather than fetching the image again.
        var loading: Task<DecodedImage?, Never>?
        var failed = false
        /// Whether its header was read for its size (`naturalSize(of:)`), found or not.
        var isProbed = false
        /// Whether it has loaded, so a load now is the cache having let it go.
        var hasLoaded = false
        /// Loads since a block showing it was last shown afresh. A cache too small for the images on screen (or under
        /// memory pressure) lets each go as another arrives, and drawing would load them in turn forever.
        var reloads = 0
        /// A file's stamp as its last load found it (`nil` with no file there), which a block shown afresh checks the
        /// file against.
        var stamp: FileStamp?
        /// Whether that check is under way.
        var isChecking = false
        /// When its last load failed (`elapsed`): a web image's server that couldn't be reached is tried again after
        /// `remoteRetryDelay` (`isRetriable`).
        var failedAt: Duration?
        /// Whether its load failed only for want of a server to answer, not for an answer that isn't an image.
        var isRetriable = false

        var isLoading: Bool {
            loading != nil
        }
    }

    /// Loads of one image while the same blocks show it, past which it waits for one to be shown afresh.
    static let maxReloads = 3

    private let entries = Mutex<[String: Entry]>([:])
    private let images = DecodedImages()
    /// How long a web image that failed for want of an answer (offline, say) waits before it's tried again.
    static let remoteRetryDelay: Duration = .seconds(30)
    /// The time since the store was made, on its clock.
    private let elapsed: @Sendable () -> Duration
    /// Whether this is a `snapshot(of:)`, which loads and checks nothing.
    private let isFrozen: Bool
    /// A snapshot's images, held for as long as it is: its cache could let them go, and nothing would load them again.
    private let pinned: [DecodedImage]
    /// Where files are checked against their images: off Swift's shared threads, which a stat stuck on a network volume
    /// that stopped answering would hold, and side by side, so one stuck holds up no other.
    private static let checks = DispatchQueue(label: "Markneat image checks", qos: .utility, attributes: .concurrent)

    convenience init(clock: some Clock<Duration> & Sendable = ContinuousClock()) {
        self.init(clock: clock, pinning: nil)
    }

    /// `pinning` makes a frozen store, holding those images.
    private init(clock: some Clock<Duration> & Sendable, pinning pinned: [DecodedImage]?) {
        elapsed = Self.elapsed(on: clock)
        isFrozen = pinned != nil
        self.pinned = pinned ?? []
    }

    private static func elapsed<C: Clock<Duration> & Sendable>(on clock: C) -> @Sendable () -> Duration {
        let start = clock.now
        return { start.duration(to: clock.now) }
    }

    func entry(for key: String) -> Entry? {
        entries.withLock { $0[key] }
    }

    /// The image's size, read from its header the first time it's asked for when it isn't loaded yet, so a block is
    /// measured at its image's size before it shows: an image that grew as it loaded on screen would push everything
    /// below it. Any thread; web images, and files iCloud hasn't downloaded, wait for their load instead.
    func naturalSize(of reference: ImageReference) -> CGSize? {
        let key = reference.key
        let known = entries.withLock { $0[key] }
        if isFrozen || known.map({ $0.size != nil || $0.isProbed || $0.failed }) == true {
            return known?.size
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

    /// Lets go of `key`'s decoded image from the cache, as memory pressure or a full cache does; a test's stand-in for
    /// those. Whoever still holds the image (`loadNow(_:)`) still finds it here.
    func evict(_ key: String) {
        images.evict(key)
    }

    /// The decoded image, while the cache holds it or something else does (`loadNow(_:)`).
    func image(for key: String) -> NSImage? {
        images.image(for: key)
    }

    /// Starts loading `reference`, unless it's loading, failed, or loaded and still cached. `afresh` is a block showing
    /// it being shown anew (mounted), which lets an image the cache let go of load again, checks a file's image against
    /// its file, and tries a failed web image again once `remoteRetryDelay` has passed.
    func load(_ reference: ImageReference, afresh: Bool = false) {
        guard !isFrozen else {
            return
        }
        let key = reference.key
        entries.withLock { entries in
            var entry = entries[key] ?? Entry()
            if afresh, entry.reloads > 0 {
                // Kept even when this load doesn't start (the image is cached, or loading), for the next one.
                entry.reloads = 0
                entries[key] = entry
            }
            // Drawing an image the cache let go of loads it again while a check of its file is under way, which could take
            // as long as a network volume that stopped answering; the check then leaves it to that load.
            guard !entry.isLoading, !(afresh && entry.isChecking) else {
                return
            }
            if afresh, case .file(let url) = reference, entry.failed || (entry.hasLoaded && entry.stamp != nil) {
                entry.isChecking = true
                entries[key] = entry
                check(url, of: reference)
                return
            }
            if afresh, entry.failed, mayRetry(entry) {
                entry.failed = false
                entry.loading = startLoading(reference)
                entries[key] = entry
                return
            }
            guard !entry.failed else {
                return
            }
            if entry.hasLoaded {
                guard images.image(for: key) == nil, entry.reloads < Self.maxReloads else {
                    return
                }
                entry.reloads += 1
            }
            entry.loading = startLoading(reference)
            entries[key] = entry
        }
    }

    /// The image, loaded now unless it's cached or failed for good, returning once it has (or with `nil` as soon as its
    /// task is cancelled, the load going on for whoever else wants it): a printed page draws its images whether anyone
    /// scrolled to them or not, and holds what this returns so the cache can't let go of it before the page draws.
    func loadNow(_ reference: ImageReference) async -> DecodedImage? {
        let key = reference.key
        let started: (cached: DecodedImage?, loading: Task<DecodedImage?, Never>?) = entries.withLock { entries in
            var entry = entries[key] ?? Entry()
            if let loading = entry.loading {
                return (nil, loading)
            }
            if isFrozen {
                return (images.image(for: key).flatMap { image in entry.size.map { DecodedImage(image: image, size: $0, bytes: 0) } }, nil)
            }
            // Its pages are cut around what this finds, so an image that failed is tried again first: a file's as it is now.
            if entry.failed {
                guard !reference.isRemote || mayRetry(entry) else {
                    return (nil, nil)
                }
                entry.failed = false
            }
            if let image = images.image(for: key), let size = entry.size {
                return (DecodedImage(image: image, size: size, bytes: 0), nil)
            }
            entry.loading = startLoading(reference)
            entries[key] = entry
            return (nil, entry.loading)
        }
        guard let loading = started.loading else {
            return started.cached
        }
        return await Self.value(of: loading)
    }

    /// Loads `reference` off the main actor and records the result. Started inside the lock that notes it's loading,
    /// which `finish(_:_:)` waits on, so it can't finish before it's noted.
    private func startLoading(_ reference: ImageReference) -> Task<DecodedImage?, Never> {
        let key = reference.key
        return Task.detached(priority: .utility) { [self] in
            let file: URL? = if case .file(let url) = reference { url } else { nil }
            // Read before the file, so an edit made while it's read shows as a change at the next check.
            var stamp = file.flatMap(FileStamp.of)
            let (decoded, retriable) = await ImageDecoder.decode(reference)
            if decoded != nil, stamp == nil, let file {
                // The file arrived as it was read: without a stamp, nothing would check it again.
                stamp = FileStamp.of(file)
            }
            finish(key, decoded, stamp: stamp, retriable: retriable)
            return decoded
        }
    }

    /// Whether a web image that failed may be tried again: its server couldn't be reached, long enough ago.
    private func mayRetry(_ entry: Entry) -> Bool {
        guard entry.isRetriable, let failedAt = entry.failedAt else {
            return false
        }
        return elapsed() - failedAt >= Self.remoteRetryDelay
    }

    /// Compares `url`'s file with what the last load of its image found, off the main actor, and loads it again if it
    /// changed, or if it hasn't and the cache let go of the image. Started inside the lock that notes the check.
    private func check(_ url: URL, of reference: ImageReference) {
        let key = reference.key
        Self.checks.async { [self] in
            let stamp = FileStamp.of(url)
            entries.withLock { entries in
                // Forgotten meanwhile (a file just written there), which leaves it to the next load.
                guard var entry = entries[key], entry.isChecking else {
                    return
                }
                entry.isChecking = false
                // A load started meanwhile (a print's `loadNow(_:)`) reads the file as it is now.
                if !entry.isLoading, stamp != entry.stamp {
                    entry.failed = false
                    entry.loading = startLoading(reference)
                } else if !entry.isLoading, !entry.failed, images.image(for: key) == nil, entry.reloads < Self.maxReloads {
                    entry.reloads += 1
                    entry.loading = startLoading(reference)
                }
                entries[key] = entry
            }
        }
    }

    /// A store of `references`' images as this one has them now, which never loads or checks anything: a print's pages,
    /// cut around these sizes, keep them whatever another window showing them afresh loads meanwhile.
    func snapshot(of references: some Sequence<ImageReference>) -> ImageStore {
        let known = entries.withLock { entries in
            references.map { reference in
                let key = reference.key
                let size = entries[key]?.size
                return (key, size, images.image(for: key).flatMap { image in size.map { DecodedImage(image: image, size: $0, bytes: 0) } })
            }
        }
        let copy = ImageStore(clock: ContinuousClock(), pinning: known.compactMap(\.2))
        copy.entries.withLock { copied in
            for (key, size, decoded) in known {
                var entry = Entry()
                entry.size = size
                entry.isProbed = true
                if let decoded {
                    entry.hasLoaded = true
                    copy.images.insert(decoded, for: key)
                }
                copied[key] = entry
            }
        }
        return copy
    }

    /// `load`'s result, or `nil` as soon as the waiting task is cancelled, the load itself going on.
    private static func value(of load: Task<DecodedImage?, Never>) async -> DecodedImage? {
        let waiter = LoadWaiter()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                waiter.wait(continuation)
                if Task.isCancelled {
                    waiter.resume(nil)
                }
                Task {
                    waiter.resume(await load.value)
                }
            }
        } onCancel: {
            waiter.resume(nil)
        }
    }

    /// Records a load's result, with the stamp of the file it read (`nil` for none, or a test's result, which no
    /// check then reloads) and whether a failure is worth trying again later, and tells the lists; a test's way to
    /// load an image without waiting on one.
    func finish(_ key: String, _ decoded: DecodedImage?, stamp: FileStamp? = nil, retriable: Bool = false) {
        entries.withLock { entries in
            var entry = entries[key] ?? Entry()
            entry.loading = nil
            let changed = stamp != entry.stamp
            entry.stamp = stamp
            if let decoded {
                entry.size = decoded.size
                entry.hasLoaded = true
                images.insert(decoded, for: key)
            } else {
                // Kept, or drawing would ask again forever, until its file changes or its server can be reached again
                // (`load(_:afresh:)`); a size its header gave keeps the space it takes.
                entry.failed = true
                entry.failedAt = elapsed()
                entry.isRetriable = retriable
                if changed {
                    // Deleted or broken since it loaded: it shows as missing, not as it was.
                    images.remove(key)
                }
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

/// Decoded images by key, which macOS may empty under memory pressure; an image the cache let go of that something else
/// still holds (a print laying out every image of a document at once) is still found, by a weak reference.
/// `@unchecked`: `NSCache` is thread-safe, and the weak table is read and written under its lock.
private nonisolated final class DecodedImages: @unchecked Sendable {
    private let cache: NSCache<NSString, ImageBox> = {
        let cache = NSCache<NSString, ImageBox>()
        cache.totalCostLimit = 256 * 1_024 * 1_024
        return cache
    }()
    private let held = Mutex(NSMapTable<NSString, NSImage>(keyOptions: .copyIn, valueOptions: .weakMemory))

    func image(for key: String) -> NSImage? {
        cache.object(forKey: key as NSString)?.image ?? held.withLock { $0.object(forKey: key as NSString) }
    }

    func insert(_ decoded: DecodedImage, for key: String) {
        // An object costing more than the limit is let go of as soon as it's put in.
        cache.setObject(ImageBox(image: decoded.image), forKey: key as NSString, cost: min(decoded.bytes, cache.totalCostLimit / 4))
        held.withLock { $0.setObject(decoded.image, forKey: key as NSString) }
    }

    func remove(_ key: String) {
        cache.removeObject(forKey: key as NSString)
        held.withLock { $0.removeObject(forKey: key as NSString) }
    }

    func evict(_ key: String) {
        cache.removeObject(forKey: key as NSString)
    }
}

/// One wait on a load, resumed once: by the load's end or by the waiting task's cancellation, whichever comes first.
private nonisolated final class LoadWaiter: Sendable {
    private let continuation = Mutex<CheckedContinuation<DecodedImage?, Never>?>(nil)

    func wait(_ continuation: CheckedContinuation<DecodedImage?, Never>) {
        self.continuation.withLock { $0 = continuation }
    }

    func resume(_ decoded: DecodedImage?) {
        continuation.withLock { continuation in
            continuation?.resume(returning: decoded)
            continuation = nil
        }
    }
}

private nonisolated final class ImageBox {
    let image: NSImage

    init(image: NSImage) {
        self.image = image
    }
}
