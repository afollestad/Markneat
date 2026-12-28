import Foundation

/// A sketch as the canvas hands it over: its PNG, strokes and all (`SketchChunk`), and its canvas's size in points.
public struct SketchFile: Equatable, Sendable {
    public let png: Data
    public let size: CGSize
    /// The image in the note it was opened from; `nil` for a new one.
    public var source: String?
    /// Opened from a locked image, whose contents nothing may keep.
    public var isLocked = false
    /// What it's kept as when it was drawn before the app ended (`EditorController.resumeSketch(_:)`), so not in the note
    /// yet, unchanged or not.
    public var draft: UUID?
    /// Its canvas went before the person was done with it.
    public var isUnfinished = false

    public init(png: Data, size: CGSize) {
        self.png = png
        self.size = size
    }
}
