import Foundation

/// A rough guess at how long a password holds out against someone with a locked file, who can try one after another.
public enum PasswordStrength {
    /// About ten random lowercase letters: years of guessing on one graphics card at `NoteKeyParameters`' cost, not days.
    private static let enoughBits = 42.0

    public static func isEasyToGuess(_ password: String) -> Bool {
        bits(in: password) < enoughBits
    }

    private static func bits(in password: String) -> Double {
        let password = withoutClosingSymbols(password)
        // Guessing starts with well-known words and years, so each counts as one character, as does a run ("aaaa", "1234").
        let folded = password.lowercased()
            .replacingOccurrences(of: wellKnown, with: "a", options: .regularExpression)
            .replacingOccurrences(of: "(19|20)[0-9]{2}", with: "0", options: .regularExpression)
        let codes = folded.unicodeScalars.map { Int($0.value) }
        let counted = min(codes.count, 1) + zip(codes, codes.dropFirst()).count { abs($0 - $1) > 1 }
        return Double(counted) * log2(alphabet(of: password))
    }

    /// Symbols after the last letter ("@123", "!!"), or in a password with none, are too common to make it any harder to guess.
    private static func withoutClosingSymbols(_ password: String) -> String {
        let scalars = password.unicodeScalars
        let end = scalars.lastIndex(where: \.properties.isAlphabetic) ?? scalars.startIndex
        return String(scalars[..<end]) + String(String.UnicodeScalarView(scalars[end...].filter { !isSymbol($0) }))
    }

    /// How many characters each of the password's could have been.
    private static func alphabet(of password: String) -> Double {
        let scalars = password.unicodeScalars
        var size = 0.0
        if scalars.contains(where: { $0.isASCII && $0.properties.isAlphabetic }) {
            size += 26
        }
        if scalars.contains(where: isDigit) {
            size += 10
        }
        // One leading capital is too common to count, as are the spaces between words.
        if scalars.dropFirst().contains(where: \.properties.isUppercase) {
            size += 26
        }
        if scalars.contains(where: { isSymbol($0) && $0 != " " }) {
            size += 33
        }
        if scalars.contains(where: { !$0.isASCII }) {
            size += 33
        }
        return max(size, 1)
    }

    private static func isDigit(_ scalar: Unicode.Scalar) -> Bool {
        ("0"..."9").contains(scalar)
    }

    private static func isSymbol(_ scalar: Unicode.Scalar) -> Bool {
        scalar.isASCII && !scalar.properties.isAlphabetic && !isDigit(scalar)
    }

    private static let wellKnown = "p[a@][s$5]{2}w[o0]rd|qwertyuiop|qwerty|asdfghjkl|1q2w3e4r|[1!]qaz[2@]wsx|q1w2e3r4"
        + "|letmein|welcome|iloveyou|markneat"
}
