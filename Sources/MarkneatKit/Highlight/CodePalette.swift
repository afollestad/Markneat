/// Code's colors by token kind (Xcode's default theme's), as sRGB hex, for every screen that colors code alike.
public enum CodePalette {
    public static func colors(for kind: CodeTokenKind) -> (light: UInt32, dark: UInt32) {
        switch kind {
        case .keyword:
            (0x9B2393, 0xFF7AB2)
        case .string:
            (0xC41A16, 0xFF8170)
        case .comment:
            (0x5D6C79, 0x7F8C98)
        case .number:
            (0x1C00CF, 0xD9C97C)
        case .attribute:
            (0x815F03, 0xCC9768)
        case .tag:
            (0x0B4F79, 0x5DD8FF)
        case .key:
            (0x326D74, 0x67B7A4)
        }
    }
}
