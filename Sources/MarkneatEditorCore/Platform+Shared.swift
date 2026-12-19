// Spelled once for both: each platform's own returns optionals where the other's doesn't.
extension PlatformFont {
    nonisolated static func make(_ descriptor: PlatformFontDescriptor, size: CGFloat) -> PlatformFont? {
        PlatformFont(descriptor: descriptor, size: size)
    }

    nonisolated var family: String? {
        familyName
    }
}

extension PlatformFontDescriptor {
    nonisolated func withTraits(_ traits: SymbolicTraits) -> PlatformFontDescriptor? {
        withSymbolicTraits(traits)
    }
}
