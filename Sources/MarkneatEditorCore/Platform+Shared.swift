// Spelled once for both: each platform's own returns optionals where the other's doesn't.
extension PlatformFont {
    nonisolated static func make(_ descriptor: PlatformFontDescriptor, size: CGFloat) -> PlatformFont? {
        PlatformFont(descriptor: descriptor, size: size)
    }

    nonisolated var family: String? {
        familyName
    }

    /// The font with digits all one width, or unchanged in a font without tabular figures.
    nonisolated func withMonospacedDigits() -> PlatformFont {
        // CoreText's keys: AppKit and UIKit name these differently.
        let digits = [
            kCTFontFeatureTypeIdentifierKey as String: kNumberSpacingType,
            kCTFontFeatureSelectorIdentifierKey as String: kMonospacedNumbersSelector
        ]
        return PlatformFont.make(fontDescriptor.addingAttributes([.featureSettings: [digits]]), size: pointSize) ?? self
    }
}

extension PlatformFontDescriptor {
    nonisolated func withTraits(_ traits: SymbolicTraits) -> PlatformFontDescriptor? {
        withSymbolicTraits(traits)
    }
}
