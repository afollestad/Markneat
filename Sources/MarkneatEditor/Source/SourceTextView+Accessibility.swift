import AppKit

/// Tells the app VoiceOver is reading, as `BlockListCanvas` does.
extension SourceTextView {
    override func accessibilityString(for range: NSRange) -> String? {
        reportReading()
        return super.accessibilityString(for: range)
    }

    override func accessibilityAttributedString(for range: NSRange) -> NSAttributedString? {
        reportReading()
        return super.accessibilityAttributedString(for: range)
    }

    private func reportReading() {
        if isVoiceOverOn() {
            controller?.onVoiceOverRead?()
        }
    }
}
