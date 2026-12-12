import Foundation
import FoundationModels
import MarkneatKit
import NaturalLanguage
import Synchronization

/// Summaries from Apple's on-device model (`Sources/MarkneatKit/AGENTS.md`).
package struct SystemModelSummarizer: DocumentSummarizer {
    /// Not told the file's name: runs are keyed by the text alone (`SummaryInput.digest`).
    private static let instructions = """
        You write the line a file list shows under a note's name. The list already shows the name, so the line adds what \
        the name doesn't say: the note's specifics. Reply with one sentence or phrase of at most 12 words, in the note's \
        own language. Never repeat the name or the note's title, and never begin with "This note", "The note", or "It". \
        Reply with the line alone: no preamble, no quotes.
        """
    private static let longestLine = 200
    /// Reserved for the instructions and the answer: the input is counted a token a character, which holds for CJK
    /// text and leaves room in English.
    private static let reservedTokens = 600

    /// Read only once the model is ready (mid-download it may report less), then kept: each read takes ~10 ms.
    private static let readyLimit = Mutex<Int?>(nil)

    package init() {}

    package var inputLimit: Int {
        if let limit = Self.readyLimit.withLock({ $0 }) {
            return limit
        }
        let model = SystemLanguageModel.default
        // Any budget past an excerpt's will do: a file read meanwhile is provisional, and read again at its next check.
        guard model.isAvailable else {
            return 4_096 - Self.reservedTokens
        }
        let limit = max(0, model.contextSize - Self.reservedTokens)
        Self.readyLimit.withLock { $0 = limit }
        return limit
    }

    package var version: Int {
        2
    }

    package var isAvailable: Bool {
        SystemLanguageModel.default.isAvailable
    }

    @concurrent
    package func summarize(_ text: String) async -> SummaryOutcome {
        let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
        guard model.isAvailable else {
            return .unavailable
        }
        // A fresh session for each note, so one note's text never reaches another's summary.
        let session = LanguageModelSession(model: model, instructions: Self.instructions)
        let language = Self.namedLanguage(of: text)
        do {
            let response = try await session.respond(
                to: Self.prompt(for: text, in: language),
                options: GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 60)
            )
            return Self.outcome(of: response.content, language: language)
        } catch {
            return Self.outcome(of: error)
        }
    }

    /// The language `prompt(for:in:)` names, the one the answer then keeps. A Latin-script language is named only when
    /// it's one of `preferred`, since an English list of place or people's names reads as Indonesian, Dutch, or Spanish;
    /// and beside another preferred Latin-script language, only as a sure guess, which a list's opening often isn't.
    static func namedLanguage(of text: String, preferred: [String] = Locale.preferredLanguages) -> NLLanguage? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let (language, confidence) = recognizer.languageHypotheses(withMaximum: 1).first else {
            return nil
        }
        guard isLatin(language.rawValue) else {
            return language
        }
        let code = Locale.Language(identifier: language.rawValue).languageCode
        let preferredCodes = preferred.filter(isLatin).map { Locale.Language(identifier: $0).languageCode }
        guard preferredCodes.contains(code), confidence >= 0.9 || preferredCodes.allSatisfy({ $0 == code }) else {
            return nil
        }
        return language
    }

    /// Bare, a note worded as a request ("Write a poem about…") is carried out rather than described; wrapped, the
    /// answer drifts to English unless the lead names the note's language.
    static func prompt(for text: String, in language: NLLanguage?) -> String {
        let name = language.flatMap { Locale(identifier: "en").localizedString(forLanguageCode: $0.rawValue) }
        return "Describe this note\(name.map { ", in \($0)" } ?? ""):\n<note>\n\(text)\n</note>"
    }

    private static func isLatin(_ identifier: String) -> Bool {
        Locale.Language(identifier: Locale.Language(identifier: identifier).maximalIdentifier).script == .latin
    }

    /// The answer's first line, unquoted, capitalized, and without a "This note is about" lead; an empty or apologetic
    /// one is a decline.
    static func outcome(of answer: String, language: NLLanguage?) -> SummaryOutcome {
        var line = answer.split(whereSeparator: \.isNewline).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        // Only a pair around the whole line, not quoted titles at its ends, as 「進撃の巨人」と「鬼滅の刃」.
        let pairs: [(Character, Character)] = [("\"", "\""), ("“", "”"), ("”", "”"), ("'", "'"), ("‘", "’"), ("「", "」")]
        if line.count > 1, let pair = pairs.first(where: { line.first == $0.0 && line.last == $0.1 }) {
            let inner = line.dropFirst().dropLast()
            if !quotes(pair.0, in: inner), !quotes(pair.1, in: inner) {
                line = inner.trimmingCharacters(in: .whitespaces)
            }
        }
        for lead in ["This note is about ", "The note is about "] where line.hasPrefix(lead) && line.count > lead.count {
            line = String(line.dropFirst(lead.count))
        }
        // Before casing, which in Turkish would make "i'm sorry" "İ'm sorry".
        let lowered = line.lowercased()
        let refusals = ["i'm sorry", "i’m sorry", "i am sorry", "sorry,", "i can't", "i can’t", "i cannot", "as an ai"]
        guard !line.isEmpty, !refusals.contains(where: lowered.hasPrefix) else {
            return .declined
        }
        // An inner capital marks a name, as "iPhone".
        let isName = line.prefix(while: \.isLetter).dropFirst().contains(where: \.isUppercase)
        if line.first?.isLowercase == true, !isName {
            // In the language the prompt named, not a guess: a line is too short, and an English note of Turkish names
            // reads as Turkish, whose "i" capitalizes to "İ".
            line = line.prefix(1).capitalized(with: language.map { Locale(identifier: $0.rawValue) }) + line.dropFirst()
        }
        return .summary(line.count > longestLine ? String(line.prefix(longestLine - 1)) + "…" : line)
    }

    /// Whether `text` holds `mark` other than as an apostrophe between two letters, as in "Mia's".
    private static func quotes(_ mark: Character, in text: Substring) -> Bool {
        text.indices.contains { index in
            guard text[index] == mark else {
                return false
            }
            let next = text.index(after: index)
            let isApostrophe = "'’".contains(mark) && index > text.startIndex && text[text.index(before: index)].isLetter
                && next < text.endIndex && text[next].isLetter
            return !isApostrophe
        }
    }

    /// Final for errors this text would meet again; anything else, an unknown case too, is tried again later.
    static func outcome(of error: any Error) -> SummaryOutcome {
        if #available(macOS 27, iOS 27, *), let error = error as? LanguageModelError {
            switch error {
            case .rateLimited(let limit):
                return .rateLimited(retryAfter: limit.resetDate.map { .seconds($0.timeIntervalSinceNow) })
            case .contextSizeExceeded, .guardrailViolation, .refusal, .unsupportedCapability, .unsupportedTranscriptContent,
                .unsupportedGenerationGuide, .unsupportedLanguageOrLocale:
                return .declined
            default:
                return .unavailable
            }
        }
        if let error = error as? LanguageModelSession.GenerationError {
            switch error {
            case .exceededContextWindowSize, .guardrailViolation, .unsupportedGuide, .unsupportedLanguageOrLocale, .decodingFailure,
                .refusal:
                return .declined
            case .rateLimited:
                return .rateLimited(retryAfter: nil)
            default:
                return .unavailable
            }
        }
        return .unavailable
    }
}
