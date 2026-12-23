import AppKit
import MarkneatSnapshotSupport
@preconcurrency import SnapshotTesting
import SwiftUI
import Testing

@testable import Markneat

private let appKitSnapshotScale: CGFloat = 2
// The environment override intentionally simulates this cross-renderer fallback.
// Per-call `forceFixedScale` snapshots remain at their caller-provided precision.
private let automaticOneXFallbackPrecision: Float = 0.9

struct SnapshotComparisonPrecision: Equatable {
    let pixel: Float
    let perceptual: Float
}

func fixedScaleSnapshotComparisonPrecision(
    precision: Float,
    perceptualPrecision: Float,
    relaxesForAutomaticOneXFallback: Bool
) -> SnapshotComparisonPrecision {
    guard relaxesForAutomaticOneXFallback else {
        return SnapshotComparisonPrecision(pixel: precision, perceptual: perceptualPrecision)
    }
    return SnapshotComparisonPrecision(
        pixel: min(precision, automaticOneXFallbackPrecision),
        perceptual: min(perceptualPrecision, automaticOneXFallbackPrecision)
    )
}

/// Picks the renderer for one comparison: SnapshotTesting's native AppKit path on a Retina
/// display, and a fixed-scale capture when headless CI exposes only a 1x screen. The 1x path
/// normalizes the stored 2x reference in memory rather than expecting a 1x baseline, which is
/// why baselines stay recorded at 2x and must never be re-recorded against a 1x runner.
func macSnapshotImage(
    precision: Float = defaultPixelPrecision,
    perceptualPrecision: Float = defaultPerceptualPrecision,
    forceFixedScale: Bool = false
) -> Snapshotting<NSViewController, NSImage> {
    if usesNativeSnapshotRenderer, !forceFixedScale {
        return .image(precision: precision, perceptualPrecision: perceptualPrecision)
    }
    let usesOneXFallback = usesAutomaticOneXFallback(
        forceFixedScale: forceFixedScale,
        isFixedScaleRendererForced: isFixedScaleSnapshotRendererForced,
        screenScale: NSScreen.main?.backingScaleFactor ?? 1
    )
    let comparisonPrecision = fixedScaleSnapshotComparisonPrecision(
        precision: precision,
        perceptualPrecision: perceptualPrecision,
        relaxesForAutomaticOneXFallback: usesOneXFallback
    )
    let diffing = snapshotImageDiffing(
        precision: comparisonPrecision.pixel,
        perceptualPrecision: comparisonPrecision.perceptual,
        normalizesToOneX: usesOneXFallback
    )
    return Snapshotting(pathExtension: "png", diffing: diffing) { controller in
        MainActor.assumeIsolated {
            renderFixedScaleSnapshotImage(
                for: controller.view,
                usesOneXFallback: usesOneXFallback
            )
        }
    }
}

private var usesNativeSnapshotRenderer: Bool {
    !isFixedScaleSnapshotRendererForced
        && (NSScreen.main?.backingScaleFactor ?? 1) >= appKitSnapshotScale
}

private var isFixedScaleSnapshotRendererForced: Bool {
    ProcessInfo.processInfo.environment["MARKNEAT_FORCE_FIXED_SCALE_SNAPSHOTS"] == "true"
}

func usesAutomaticOneXFallback(
    forceFixedScale: Bool,
    isFixedScaleRendererForced: Bool,
    screenScale: CGFloat
) -> Bool {
    !forceFixedScale && (isFixedScaleRendererForced || screenScale < appKitSnapshotScale)
}

@MainActor
private func renderFixedScaleSnapshotImage(
    for view: NSView,
    usesOneXFallback: Bool
) -> NSImage {
    let bounds = view.bounds
    guard bounds.width > 0, bounds.height > 0 else {
        fatalError("View not renderable to image at size \(bounds.size)")
    }
    // Direct higher-scale caching can drop lazy SwiftUI List subviews. Capture at the
    // display's native scale so every visible row reaches the snapshot, then normalize
    // the reference during comparison when the display can only produce a 1× image.
    guard let sourceRep = view.bitmapImageRepForCachingDisplay(in: bounds) else {
        fatalError("Unable to create native snapshot representation at size \(bounds.size)")
    }
    view.cacheDisplay(in: bounds, to: sourceRep)
    let capturedImage = NSImage(size: bounds.size)
    capturedImage.addRepresentation(sourceRep)

    let targetPixelsWide = Int(bounds.width * appKitSnapshotScale)
    let targetPixelsHigh = Int(bounds.height * appKitSnapshotScale)
    if usesOneXFallback {
        guard sourceRep.pixelsWide > Int(bounds.width) || sourceRep.pixelsHigh > Int(bounds.height),
              let sourceImage = sourceRep.cgImage else {
            return capturedImage
        }
        return renderSnapshotImage(sourceImage, in: bounds, scale: 1)
    }
    if sourceRep.pixelsWide == targetPixelsWide, sourceRep.pixelsHigh == targetPixelsHigh {
        return capturedImage
    }

    guard let imageToScale = sourceRep.cgImage else {
        fatalError("Unable to create native snapshot image at size \(bounds.size)")
    }
    return renderSnapshotImage(imageToScale, in: bounds, scale: appKitSnapshotScale)
}

private func snapshotImageDiffing(
    precision: Float,
    perceptualPrecision: Float,
    normalizesToOneX: Bool
) -> Diffing<NSImage> {
    let imageDiffing = Diffing<NSImage>.image(
        precision: precision,
        perceptualPrecision: perceptualPrecision
    )
    guard normalizesToOneX else {
        return imageDiffing
    }
    return .diff(
        toData: imageDiffing.toData,
        fromData: imageDiffing.fromData
    ) { reference, failure in
        MainActor.assumeIsolated {
            let images = oneXSnapshotImagesNormalizingCornerBackground(
                reference: reference,
                failure: failure
            )
            return imageDiffing.diffV2(
                images.reference,
                images.failure
            )
        }
    }
}

@MainActor
func oneXSnapshotImagesNormalizingCornerBackground(
    reference: NSImage,
    failure: NSImage
) -> (reference: NSImage, failure: NSImage) {
    guard let referenceImage = oneXSnapshotImage(reference),
          let failureImage = oneXSnapshotImage(failure) else {
        return (reference, failure)
    }
    let referenceBackgroundPixel = snapshotCornerBackgroundPixel(in: referenceImage.bitmap)
    let failureBackgroundPixel = snapshotCornerBackgroundPixel(in: failureImage.bitmap)
    guard referenceImage.bitmap.pixelsWide == failureImage.bitmap.pixelsWide,
          referenceImage.bitmap.pixelsHigh == failureImage.bitmap.pixelsHigh,
          let referenceBackground = referenceBackgroundPixel,
          let failureBackground = failureBackgroundPixel,
          referenceBackground != failureBackground else {
        return (
            snapshotImage(from: referenceImage.bitmap, size: referenceImage.size),
            snapshotImage(from: failureImage.bitmap, size: failureImage.size)
        )
    }
    guard let normalizedReference = copySnapshotBitmap(referenceImage.bitmap),
          let normalizedFailure = copySnapshotBitmap(failureImage.bitmap) else {
        return (
            snapshotImage(from: referenceImage.bitmap, size: referenceImage.size),
            snapshotImage(from: failureImage.bitmap, size: failureImage.size)
        )
    }

    replaceSnapshotPixels(
        matching: referenceBackground,
        with: .canonicalBackground,
        in: normalizedReference
    )
    replaceSnapshotPixels(
        matching: failureBackground,
        with: .canonicalBackground,
        in: normalizedFailure
    )
    guard let normalizedReferenceImage = snapshotImageCopyingBitmapData(
        from: normalizedReference,
        size: referenceImage.size
    ),
        let normalizedFailureImage = snapshotImageCopyingBitmapData(
            from: normalizedFailure,
            size: failureImage.size
        ) else {
        return (
            snapshotImage(from: referenceImage.bitmap, size: referenceImage.size),
            snapshotImage(from: failureImage.bitmap, size: failureImage.size)
        )
    }
    return (normalizedReferenceImage, normalizedFailureImage)
}

@MainActor
private func oneXSnapshotImage(_ image: NSImage) -> (bitmap: NSBitmapImageRep, size: CGSize)? {
    guard let sourceImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
        return nil
    }
    let bounds = CGRect(origin: .zero, size: image.size)
    return (renderSnapshotRepresentation(sourceImage, in: bounds, scale: 1), bounds.size)
}

@MainActor
private func renderSnapshotImage(
    _ sourceImage: CGImage,
    in bounds: CGRect,
    scale: CGFloat
) -> NSImage {
    let bitmapRep = renderSnapshotRepresentation(sourceImage, in: bounds, scale: scale)
    return snapshotImage(from: bitmapRep, size: bounds.size)
}

private func snapshotImage(from bitmap: NSBitmapImageRep, size: CGSize) -> NSImage {
    let image = NSImage(size: size)
    image.addRepresentation(bitmap)
    return image
}

/// Hosts `rootView` in an off-screen window, laid out and drawn; `closeSnapshotWindow(_:controller:)` ends it.
@MainActor
func openSnapshotWindow(
    _ rootView: AnyView,
    size: CGSize,
    appearanceName: NSAppearance.Name = .aqua,
    fieldFont: Font
) -> (window: NSWindow, controller: NSHostingController<AnyView>) {
    primeFieldHeights(for: fieldFont)
    let controller = NSHostingController(rootView: rootView)
    controller.view.frame = CGRect(origin: .zero, size: size)
    controller.view.appearance = NSAppearance(named: appearanceName)
    // Position the snapshot window far off-screen so the real cursor position cannot
    // land inside its bounds and trigger hover effects on controls (e.g. a Picker
    // rendering a hovered background behind its selected label). Without this the
    // off-screen window still sits in the primary-display coordinate space and picks
    // up the global mouse position mid-render, producing flaky snapshots.
    let offscreenOrigin = CGPoint(x: -size.width - 1000, y: -size.height - 1000)
    let window = NSWindow(
        contentRect: CGRect(origin: offscreenOrigin, size: size),
        styleMask: [.borderless],
        backing: .buffered,
        defer: false
    )
    configureSnapshotWindow(window, controller: controller, appearanceName: appearanceName)
    settleSnapshotWindow(window, controller: controller)
    return (window, controller)
}

/// SwiftUI sizes a `TextField` by a line height it caches for the last three fonts, by each font's address without
/// keeping the font, so a font made where a freed one was takes that one's height. Filling the cache with fonts of the
/// snapshot's own height leaves no wrong one to take.
@MainActor
private func primeFieldHeights(for font: Font) {
    let host = NSHostingView(rootView: FieldsInEveryWeight(font: font))
    host.frame = CGRect(x: 0, y: 0, width: 300, height: 400)
    host.layoutSubtreeIfNeeded()
}

/// Fields of one height, each in a font of its own: more than the cache holds, as one that finds a stale height there
/// pushes nothing out.
struct FieldsInEveryWeight: View {
    private static let weights: [Font.Weight] = [.ultraLight, .thin, .light, .regular, .medium, .semibold, .bold, .heavy, .black]
    let font: Font

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Self.weights, id: \.self) { weight in
                TextField("", text: .constant("")).font(font.weight(weight))
            }
        }
    }
}

@MainActor
private func configureSnapshotWindow(
    _ window: NSWindow,
    controller: NSViewController,
    appearanceName: NSAppearance.Name
) {
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: appearanceName)
    window.backgroundColor = .windowBackgroundColor
    window.contentViewController = controller
}

@MainActor
private func settleSnapshotWindow(_ window: NSWindow, controller: NSHostingController<AnyView>) {
    window.makeFirstResponder(nil)
    window.layoutIfNeeded()
    window.displayIfNeeded()
    prepareSnapshotSubviews(in: controller.view)
    controller.view.layoutSubtreeIfNeeded()
    controller.view.displayIfNeeded()
}

@MainActor
private func prepareSnapshotSubviews(in view: NSView) {
    // Empty behind-window materials sample the host desktop; one hosting content stays, so its snapshot fails rather than
    // recording without that content. SwiftUI resets blendingMode on layout but leaves isHidden.
    if let effectView = view as? NSVisualEffectView, effectView.blendingMode == .behindWindow, effectView.subviews.isEmpty {
        effectView.isHidden = true
    }
    view.subviews.forEach(prepareSnapshotSubviews)
}

@MainActor
func closeSnapshotWindow(
    _ window: NSWindow,
    controller: NSHostingController<AnyView>
) {
    // Replace the root while it is still window-attached so SwiftUI tears down the view's
    // observations before the window goes; detaching the controller alone can leave them
    // registered past the end of the test on macOS 26.
    controller.rootView = AnyView(EmptyView())
    controller.view.layoutSubtreeIfNeeded()
    window.contentViewController = nil
    window.contentView = nil
    window.close()
}

@MainActor
private func renderSnapshotRepresentation(
    _ sourceImage: CGImage,
    in bounds: CGRect,
    scale: CGFloat
) -> NSBitmapImageRep {
    guard let bitmapRep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(bounds.width * scale),
        pixelsHigh: Int(bounds.height * scale),
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bitmapFormat: [],
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        fatalError("Unable to create snapshot bitmap representation at size \(bounds.size)")
    }
    bitmapRep.size = bounds.size
    guard let context = NSGraphicsContext(bitmapImageRep: bitmapRep) else {
        fatalError("Unable to create snapshot graphics context at size \(bounds.size)")
    }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    context.cgContext.interpolationQuality = .high
    context.cgContext.draw(sourceImage, in: bounds)
    context.flushGraphics()
    NSGraphicsContext.restoreGraphicsState()
    return bitmapRep
}

/// Renders `makeView` into a real `NSWindow` and compares it against the stored baseline.
///
/// The window is not incidental. A bare `NSHostingController` with no window display pass
/// captures sidebar `List` content with custom section headers as a blank background, so the
/// hosting controller must be installed in a window and driven through `displayIfNeeded()`.
///
/// `colorScheme` sets the SwiftUI environment *and* the hosting `NSAppearance` together; a
/// dark-mode snapshot that moves only one of them renders AppKit-backed colors such as
/// `separatorColor` for the wrong appearance.
///
/// `fieldFont` is the font of the view's `TextField`s (`primeFieldHeights(for:)`).
@MainActor
func assertMacSnapshot<V: View>(
    _ makeView: @autoclosure () -> V,
    size: CGSize,
    named: String? = nil,
    colorScheme: ColorScheme = .light,
    fieldFont: Font = .body,
    precision: Float = defaultPixelPrecision,
    perceptualPrecision: Float = defaultPerceptualPrecision,
    forceFixedScale: Bool = false,
    fileID: StaticString = #fileID,
    filePath: StaticString = #filePath,
    testName: String = #function,
    line: UInt = #line,
    column: UInt = #column
) {
    autoreleasepool {
        let view = makeView()
        let appearanceName: NSAppearance.Name = colorScheme == .dark ? .darkAqua : .aqua

        let rootView = view
            .snapshotEnvironment(colorScheme)
            .appAccent(SnapshotAccent.color)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .background(Color(nsColor: .windowBackgroundColor))

        let (window, controller) = openSnapshotWindow(AnyView(rootView), size: size, appearanceName: appearanceName, fieldFont: fieldFont)
        defer { closeSnapshotWindow(window, controller: controller) }

        #expect(
            controller.view.bounds.size == size,
            "Snapshot host laid out at an unexpected size",
            sourceLocation: sourceLocation(fileID: fileID, filePath: filePath, line: line, column: column)
        )

        assertSnapshot(
            of: controller,
            as: macSnapshotImage(
                precision: precision,
                perceptualPrecision: perceptualPrecision,
                forceFixedScale: forceFixedScale
            ),
            named: named,
            record: snapshotRecordMode,
            fileID: fileID,
            file: filePath,
            testName: testName,
            line: line,
            column: column
        )
    }
}
