import MarkneatKit
import Synchronization

/// The images rendered views show, by `ImageReference.key`, shared by every window so each loads once.
///
/// Layout reads an image's natural size on any thread (`ImageCell` asks while the measurer lays a block out off the main
/// actor); drawing reads the decoded image on the main actor. Sizes are kept for good, but decoded images live in a cache
/// that lets them go past its limit and as memory runs critically short, after which drawing one loads it again, unless something
/// still holds it (a print, `loadNow(_:)`). When a load finishes, lists lay out again the blocks that show it (`didLoad`,
/// `BlockListEngine+Images.swift`). One load of an image runs at a time, which everyone asking for it shares.
///
/// Nothing is final: a block shown afresh checks its file's image against the file (`FileStamp.of(_:)`), and tries a
/// failure again once it may be (`mayRetry(_:)`). A print (`loadNow(_:)`) checks a file's image too, whether a block
/// showing it was shown afresh or not, tries a file's image that failed again, and a web image as a block shown afresh
/// would, then cuts its pages around a `snapshot(of:)` of them, which nothing changes.
nonisolated public final class ImageStore: Sendable {
    public static let shared = ImageStore(clock: ContinuousClock(), followsMemoryPressure: true)
    /// Posted on the main actor with the loaded image's key under `keyInfo`, whether it loaded or failed.
    package static let didLoad = Notification.Name("MarkneatImageStoreDidLoad")
    package static let keyInfo = "key"

    package struct Entry: Sendable {
        /// In points, one per pixel, as a browser shows an image without a size of its own.
        package var size: CGSize?
        /// The load under way, which `loadNow(_:)` waits on rather than fetching the image again.
        package var loading: Task<DecodedImage?, Never>?
        package var failed = false
        /// Whether its header was read for its size (`naturalSize(of:key:)`), found or not.
        package var isProbed = false
        /// Whether that read was left to a thread other than the main one, the image being too large to read there.
        package var isDeferred = false
        /// Whether it has loaded, so a load now is the cache having let it go.
        package var hasLoaded = false
        /// Loads since a block showing it was last shown afresh, or the cache was emptied. A cache too small for the images
        /// on screen lets each go as another arrives, and drawing would load them in turn forever.
        package var reloads = 0
        /// A file's stamp as its last load found it (`nil` with no file there), which a block shown afresh checks the
        /// file against.
        package var stamp: FileStamp?
        /// Whether that check is under way.
        package var isChecking = false
        /// When its last load failed, on `elapsed`, which `mayRetry(_:)` counts `retryDelay` from.
        package var failedAt: Duration?
        /// Whether its load failed only for want of a server to answer or a file to read, not for what it read not being
        /// an image (`ImageDecoder.Decode.isRetriable`).
        package var isRetriable = false
        /// The longest side, in pixels, it's been asked to show at (`load(_:key:afresh:side:fit:)`), which its loads
        /// decode it at: a bitmap decoded for the widest window would cost a gallery of thumbnails the whole cache. `0`
        /// until a side is known, which a load then works out from the image's header (`ImageFit`).
        package var side = 0
        /// The longest side of the image the cache holds, when it's less than the image's own (`DecodedImage.pixels`).
        package var pixels: Int?
        /// Whether the image the cache holds is a sketch's (`ImageDecoder.Decode.isSketch`).
        package var isSketch = false
        /// Whether its file is a locked image, which `forgetSealed()` lets go of.
        package var isSealed = false

        package var isLoading: Bool {
            loading != nil
        }
    }

    /// Loads of one image while the same blocks show it, past which it waits for one to be shown afresh.
    package static let maxReloads = 3

    let entries = Mutex<[String: Entry]>([:])
    private let keyring = Mutex<NoteKeyring?>(nil)
    /// What opens locked images; without one, they show as images that can't be read.
    public var keys: NoteKeyring? {
        get {
            keyring.withLock { $0 }
        }
        set {
            keyring.withLock { $0 = newValue }
        }
    }
    /// Counts `forgetSealed()`, so a load begun before one brings nothing of a locked image after it.
    let keyChanges = Atomic(0)
    let images = DecodedImages()
    /// The shared store's only, so a test's images stay whatever else the Mac runs.
    private let memoryPressure: (any DispatchSourceMemoryPressure)?
    /// How long a failure worth trying again (`Entry.isRetriable`) waits before it is.
    package static let retryDelay: Duration = .seconds(30)
    /// The time since the store was made, on its clock.
    private let elapsed: @Sendable () -> Duration
    /// Whether this is a `snapshot(of:)`, which loads and checks nothing.
    private let isFrozen: Bool
    /// Where files are checked against their images: off Swift's shared threads, which a stat stuck on a network volume
    /// that stopped answering would hold, and side by side, so one stuck holds up no other.
    static let checks = DispatchQueue(label: "Markneat image checks", qos: .utility, attributes: .concurrent)

    package convenience init(clock: some Clock<Duration> & Sendable = ContinuousClock()) {
        self.init(clock: clock, isFrozen: false)
    }

    /// A store that holds no image and never loads one, so each shows as its placeholder: a file's thumbnail reads
    /// nothing but the file (`DocumentThumbnail`).
    package static func loadingNothing() -> ImageStore {
        ImageStore(clock: ContinuousClock(), isFrozen: true)
    }

    private init(clock: some Clock<Duration> & Sendable, isFrozen: Bool = false, followsMemoryPressure: Bool = false) {
        elapsed = Self.elapsed(on: clock)
        self.isFrozen = isFrozen
        memoryPressure = followsMemoryPressure
            ? DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .global(qos: .utility)) : nil
        memoryPressure?.setEventHandler { [weak self] in
            if let self, let memoryPressure {
                memoryRanShort(memoryPressure.data)
            }
        }
        memoryPressure?.activate()
    }

    private static func elapsed<C: Clock<Duration> & Sendable>(on clock: C) -> @Sendable () -> Duration {
        let start = clock.now
        return { start.duration(to: clock.now) }
    }

    package func entry(for key: String) -> Entry? {
        entries.withLock { $0[key] }
    }

    /// The image's size, read from its header the first time it's asked for when it isn't loaded yet, so a block is
    /// measured at its image's size before it shows: an image that grew as it loaded on screen would push everything
    /// below it. Any thread; web images, and files iCloud hasn't downloaded, wait for their load instead, as do vector
    /// images too large to parse on the main actor (`ImageDecoder.maxProbedVectorBytesOnMain`) until a block holding
    /// one is measured off it. `key` is `reference.key`, which costs a digest to make for an inline image.
    package func naturalSize(of reference: ImageReference, key: String? = nil) -> CGSize? {
        let key = key ?? reference.key
        let onMain = Thread.isMainThread
        let known = entries.withLock { $0[key] }
        if isFrozen || known.map({ $0.size != nil || $0.isProbed || $0.failed || onMain && $0.isDeferred }) == true {
            return known?.size
        }
        let limit = onMain ? ImageDecoder.maxProbedVectorBytesOnMain : ImageDecoder.maxProbedVectorBytes
        let probe = ImageDecoder.probe(reference, vectorLimit: limit, keys: keys)
        return entries.withLock { entries in
            var entry = entries[key] ?? Entry()
            entry.isProbed = !probe.isDeferred
            entry.isDeferred = probe.isDeferred
            entry.isSealed = entry.isSealed || probe.isSealed
            if entry.size == nil {
                entry.size = probe.size
            }
            entries[key] = entry
            return entry.size
        }
    }

    /// Forgets what's known of `key`'s image (a failed load above all) after a file was just written there.
    package func forget(_ key: String) {
        entries.withLock { _ = $0.removeValue(forKey: key) }
        images.remove(key)
    }

    /// Lets go of every decoded image, to load again as it's drawn, but those `goneImage(for:)` keeps, which can't.
    public func emptyCache() {
        entries.withLock { entries in
            for key in entries.keys {
                entries[key]?.reloads = 0
            }
            images.empty()
        }
    }

    /// Images that may be on screen stay at a warning: letting them go would flicker, and offline a web image may not load
    /// again.
    func memoryRanShort(_ event: DispatchSource.MemoryPressureEvent) {
        images.emptyGone()
        if event.contains(.critical) {
            emptyCache()
        }
    }

    /// A test's stand-in for a full cache letting go of `key`'s decoded image.
    package func evict(_ key: String) {
        images.evict(key)
    }

    package func image(for key: String) -> PlatformImage? {
        images.image(for: key)
    }

    /// The image `key`'s file showed before it was deleted or broken, while kept, for a view that shows those
    /// (`GoneImageSwitch`).
    package func goneImage(for key: String) -> PlatformImage? {
        images.goneImage(for: key)
    }

    /// Starts loading `reference`, unless it's loading, failed, or loaded and still cached at least as large as it shows:
    /// `side` pixels on its longest side, or as `fit` comes to for its size, or its own, with neither. `afresh` is a block
    /// showing it being shown anew (mounted), which lets an image the cache let go of load again, checks a file's image
    /// against its file, and tries a failure again once it may be (`mayRetry(_:)`). `key` as in `naturalSize(of:key:)`.
    package func load(_ reference: ImageReference, key: String? = nil, afresh: Bool = false, side: Int? = nil, fit: ImageFit? = nil) {
        guard !isFrozen else {
            return
        }
        let key = key ?? reference.key
        entries.withLock { entries in
            var entry = entries[key] ?? Entry()
            // A fit comes to no side before the image's size is known: the load works it out then.
            if let asked = side ?? (fit == nil ? ImageDecoder.maxPixelSize : fit?.side(for: entry.size)),
               ImageDecoder.decodedSide(for: asked) > entry.side {
                // Kept for the loads to come, whether one starts now or not.
                entry.side = ImageDecoder.decodedSide(for: asked)
                entries[key] = entry
            }
            if afresh, entry.reloads > 0 {
                // Kept even when this load doesn't start (the image is cached, or loading), for the next one.
                entry.reloads = 0
                entries[key] = entry
            }
            guard !entry.isLoading else {
                return
            }
            // Changed or not, as reading it again would find whether it changed; a check under way leaves it to this load.
            if afresh, entry.failed, mayRetry(entry) {
                entry.failed = false
                entry.loading = startLoading(reference, key: key, side: entry.side, fit: fit)
                entries[key] = entry
                return
            }
            // Drawing an image the cache let go of loads it again while a check of its file is under way, which could take
            // as long as a network volume that stopped answering; the check then leaves it to that load.
            guard !(afresh && entry.isChecking) else {
                return
            }
            if afresh, case .file(let url) = reference, entry.failed || (entry.hasLoaded && entry.stamp != nil) {
                entry.isChecking = true
                entries[key] = entry
                check(url, of: reference, key: key, fit: fit)
                return
            }
            guard !entry.failed else {
                return
            }
            guard !entry.hasLoaded || loadsAgain(&entry, key: key) else {
                return
            }
            entry.loading = startLoading(reference, key: key, side: entry.side, fit: fit)
            entries[key] = entry
        }
    }

    /// Whether an image that has loaded loads again: shown larger than it was decoded for, the smaller one drawn
    /// meanwhile, or let go of by the cache, `maxReloads` times at most.
    private func loadsAgain(_ entry: inout Entry, key: String) -> Bool {
        if images.image(for: key) != nil {
            return entry.pixels.map { $0 < entry.side } ?? false
        }
        guard entry.reloads < Self.maxReloads else {
            return false
        }
        entry.reloads += 1
        return true
    }

    /// The image, loaded now unless it's cached (a file's, only while the file's stamp still matches) or failed for good,
    /// returning once it has (or with `nil` as soon as its task is cancelled, the load going on for whoever else wants
    /// it): a printed page draws its images whether anyone scrolled to them or not, and holds what this returns so the
    /// cache can't let go of it before the page draws. A file's stamp is read first, which a network volume that stopped
    /// answering holds until the print is cancelled, as it would a load.
    package func loadNow(_ reference: ImageReference) async -> DecodedImage? {
        let key = reference.key
        var current: FileStamp??
        if !isFrozen, case .file(let url) = reference, entries.withLock({ $0[key]?.stamp != nil }) {
            current = await Self.stamp(of: url)
            guard !Task.isCancelled else {
                return nil
            }
        }
        while true {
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
                // Printed, it's decoded as large as an image ever is, not only as large as a window showed it.
                if let image = images.image(for: key), let size = entry.size, entry.pixels.map({ $0 >= ImageDecoder.maxPixelSize }) ?? true,
                   current.map({ $0 == entry.stamp }) ?? true {
                    return (DecodedImage(image: image, size: size, bytes: 0, pixels: entry.pixels), nil)
                }
                entry.loading = startLoading(reference, key: key, side: ImageDecoder.maxPixelSize)
                entries[key] = entry
                return (nil, entry.loading)
            }
            guard let loading = started.loading else {
                return started.cached
            }
            let decoded = await Self.value(of: loading)
            // A load already under way may have been a window's, decoding smaller (the print's own blocks start some as
            // they mount): once it ends, this decodes the image again, whole.
            guard let decoded, let pixels = decoded.pixels, pixels < ImageDecoder.maxPixelSize, !Task.isCancelled else {
                return decoded
            }
        }
    }

    /// Loads `reference` off the main actor, decoded at no more than `side` pixels on its longest side (when it's `0`,
    /// none being known yet, as `fit` comes to for its size, or whole), and records the result. Started inside the lock
    /// that notes it's loading, which `finish(_:_:)` waits on, so it can't finish before it's noted.
    ///
    /// A web image decodes whole: decoding it larger later, for a wider window or a print, would fetch it again, and
    /// offline would leave it soft.
    private func startLoading(_ reference: ImageReference, key: String, side: Int, fit: ImageFit? = nil) -> Task<DecodedImage?, Never> {
        let (side, fit) = reference.isRemote ? (ImageDecoder.maxPixelSize, nil) : (side, fit)
        let begun = keyChanges.load(ordering: .sequentiallyConsistent)
        let read = { @Sendable [keys] (url: URL) in ImageReads.readFile(url, keys: keys) }
        return Task.detached(priority: .utility) { [self] in
            let decoded = side > 0
                ? await ImageDecoder.decode(reference, side: side, read: read)
                : await ImageDecoder.decode(reference, side: ImageDecoder.maxPixelSize, fit: fit, read: read)
            finish(
                key, decoded.image, stamp: decoded.stamp, retriable: decoded.isRetriable, fitted: side == 0 && fit != nil,
                sketch: decoded.isSketch, sealedAt: decoded.isSealed ? begun : nil
            )
            return decoded.image
        }
    }

    /// Whether an image that failed may be tried again: its server couldn't be reached, or its file read, long enough ago.
    private func mayRetry(_ entry: Entry) -> Bool {
        guard entry.isRetriable, let failedAt = entry.failedAt else {
            return false
        }
        return elapsed() - failedAt >= Self.retryDelay
    }

    /// Compares `url`'s file with what the last load of its image found, off the main actor, and loads it again if it
    /// changed, or if it hasn't and the cache let go of the image, at the size `fit` comes to when no side is known yet
    /// (a file that arrived after a load found nothing). Started inside the lock that notes the check.
    private func check(_ url: URL, of reference: ImageReference, key: String, fit: ImageFit?) {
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
                    entry.loading = startLoading(reference, key: key, side: entry.side, fit: fit)
                } else if !entry.isLoading, !entry.failed, images.image(for: key) == nil, entry.reloads < Self.maxReloads {
                    entry.reloads += 1
                    entry.loading = startLoading(reference, key: key, side: entry.side, fit: fit)
                }
                entries[key] = entry
            }
        }
    }

    /// A store of `references`' images as this one has them now, which never loads or checks anything: a print's pages,
    /// cut around these sizes, keep them whatever another window showing them afresh loads meanwhile.
    package func snapshot(of references: some Sequence<ImageReference>) -> ImageStore {
        let known = entries.withLock { entries in
            references.map { reference in
                let key = reference.key
                let size = entries[key]?.size
                let decoded = images.image(for: key).flatMap { image in
                    // Costing nothing, so the copy's cache never lets it go: nothing would load it again.
                    size.map { DecodedImage(image: image, size: $0, bytes: 0, pixels: entries[key]?.pixels) }
                }
                return (key, size, decoded)
            }
        }
        let copy = ImageStore(clock: ContinuousClock(), isFrozen: true)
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

    /// `url`'s file's stamp, taken on `checks`, or `nil` as soon as the waiting task is cancelled: a stat waits on a network
    /// volume that stopped answering as a read does.
    private static func stamp(of url: URL) async -> FileStamp? {
        let waiter = Waiter<FileStamp?>()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                waiter.wait(continuation)
                if Task.isCancelled {
                    waiter.resume(nil)
                }
                checks.async {
                    waiter.resume(FileStamp.of(url))
                }
            }
        } onCancel: {
            waiter.resume(nil)
        }
    }

    /// `load`'s result, or `nil` as soon as the waiting task is cancelled, the load itself going on.
    private static func value(of load: Task<DecodedImage?, Never>) async -> DecodedImage? {
        let waiter = Waiter<DecodedImage?>()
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
    /// check then reloads), and tells the lists; a test's way to load an image without waiting on one.
    /// `fitted` when the load worked its side out from the image's header (`ImageFit`), which later loads then take too;
    /// any other load's side (a print's, whole) is its own. `sealedAt` is `keyChanges` as a locked image's load began.
    package func finish(
        _ key: String, _ decoded: DecodedImage?, stamp: FileStamp? = nil, retriable: Bool = false, fitted: Bool = false, sketch: Bool = false,
        sealedAt: Int? = nil
    ) {
        entries.withLock { entries in
            guard sealedAt.map({ $0 == keyChanges.load(ordering: .sequentiallyConsistent) }) ?? true else {
                // The blocks showing it, told below, load it anew.
                entries[key] = nil
                images.remove(key)
                return
            }
            var entry = entries[key] ?? Entry()
            entry.loading = nil
            let changed = stamp != entry.stamp
            entry.stamp = stamp
            // One deleted since stays a locked image, for a relock to let go of its picture (`goneImage(for:)`).
            entry.isSealed = sealedAt != nil || stamp == nil && entry.isSealed
            if let decoded {
                entry.size = decoded.size
                entry.hasLoaded = true
                entry.pixels = decoded.pixels
                entry.isSketch = sketch
                if fitted {
                    entry.side = max(entry.side, decoded.pixels ?? 0)
                }
                images.insert(decoded, for: key)
            } else {
                // Kept, or drawing would ask again forever; a size its header gave keeps the space it takes.
                entry.failed = true
                entry.failedAt = elapsed()
                entry.isRetriable = retriable
                if changed {
                    // Deleted or broken since it loaded: it shows as missing, not as it was, but where gone images show
                    // (`goneImage(for:)`).
                    if sealedAt != nil {
                        images.remove(key)
                    } else {
                        images.retire(key)
                    }
                    entry.isSketch = false
                }
            }
            entries[key] = entry
        }
        Task { @MainActor in
            NotificationCenter.default.post(name: Self.didLoad, object: self, userInfo: [Self.keyInfo: key])
        }
    }
}

/// One wait, on a load or a stat, resumed once: by its end or by the waiting task's cancellation, whichever comes first.
private nonisolated final class Waiter<Value: Sendable>: Sendable {
    private let continuation = Mutex<CheckedContinuation<Value, Never>?>(nil)

    func wait(_ continuation: CheckedContinuation<Value, Never>) {
        self.continuation.withLock { $0 = continuation }
    }

    func resume(_ value: Value) {
        continuation.withLock { continuation in
            continuation?.resume(returning: value)
            continuation = nil
        }
    }
}
