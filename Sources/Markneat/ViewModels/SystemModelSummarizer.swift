import Foundation
import FoundationModels
import MarkneatKit
import NaturalLanguage
import Synchronization

/// Summaries from Apple's on-device model (`Sources/MarkneatKit/AGENTS.md`).
struct SystemModelSummarizer: DocumentSummarizer {
    private static let instructions = """
        You write the short line a file list shows under a note's name. Reply with one sentence of at most 12 words, in \
        the note's own language, saying what the note is about. Reply with the sentence alone: no preamble, no quotes.
        """
    private static let longestLine = 200
    /// Reserved for the instructions and the answer: the input is counted a token a character, which holds for CJK
    /// text and leaves room in English.
    private static let reservedTokens = 600

    /// Read only once the model is ready (mid-download it may report less), then kept: each read takes ~10 ms.
    private static let readyLimit = Mutex<Int?>(nil)

    var inputLimit: Int {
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

    var version: Int {
        1
    }

    var isAvailable: Bool {
        SystemLanguageModel.default.isAvailable
    }

    @concurrent
    func summarize(_ text: String) async -> SummaryOutcome {
        let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
        guard model.isAvailable else {
            return .unavailable
        }
        // A fresh session for each note, so one note's text never reaches another's summary.
        let session = LanguageModelSession(model: model, instructions: Self.instructions)
        do {
            let response = try await session.respond(
                to: Self.prompt(for: text),
                options: GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 60)
            )
            return Self.outcome(of: response.content)
        } catch {
            return Self.outcome(of: error)
        }
    }

    /// Bare, a note worded as a request ("Write a poem about…") is carried out rather than described; wrapped, the
    /// answer drifts to English unless the lead names the note's language. A Latin-script language is named only when
    /// it's one of `preferred`, since an English list of place or people's names reads as Indonesian, Dutch, or Spanish;
    /// and beside another preferred Latin-script language, only as a sure guess, which a list's opening often isn't.
    static func prompt(for text: String, preferred: [String] = Locale.preferredLanguages) -> String {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        let language = recognizer.languageHypotheses(withMaximum: 1).first.flatMap { language, confidence -> String? in
            let code = Locale.Language(identifier: language.rawValue).languageCode
            guard isLatin(language.rawValue) else {
                return Locale(identifier: "en").localizedString(forLanguageCode: language.rawValue)
            }
            let preferredCodes = preferred.filter(isLatin).map { Locale.Language(identifier: $0).languageCode }
            guard preferredCodes.contains(code), confidence >= 0.9 || preferredCodes.allSatisfy({ $0 == code }) else {
                return nil
            }
            return Locale(identifier: "en").localizedString(forLanguageCode: language.rawValue)
        }
        return "Describe this note\(language.map { ", in \($0)" } ?? ""):\n<note>\n\(text)\n</note>"
    }

    private static func isLatin(_ identifier: String) -> Bool {
        Locale.Language(identifier: Locale.Language(identifier: identifier).maximalIdentifier).script == .latin
    }

    /// The answer's first line, unquoted and without a "This note is about" lead; an empty or apologetic one is a
    /// decline.
    static func outcome(of answer: String) -> SummaryOutcome {
        var line = answer.split(whereSeparator: \.isNewline).first.map {
            $0.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\"“”'‘’「」")))
        } ?? ""
        for lead in ["This note is about ", "The note is about "] where line.hasPrefix(lead) && line.count > lead.count {
            let rest = line.dropFirst(lead.count)
            // Not "iPhone" or "macOS".
            let isName = rest.prefix { !$0.isWhitespace }.dropFirst().contains(where: \.isUppercase)
            line = isName ? String(rest) : rest.prefix(1).uppercased() + rest.dropFirst()
        }
        let lowered = line.lowercased()
        let refusals = ["i'm sorry", "i’m sorry", "i am sorry", "sorry,", "i can't", "i can’t", "i cannot", "as an ai"]
        guard !line.isEmpty, !refusals.contains(where: lowered.hasPrefix) else {
            return .declined
        }
        return .summary(line.count > longestLine ? String(line.prefix(longestLine - 1)) + "…" : line)
    }

    /// Final for errors this text would meet again; anything else, an unknown case too, is tried again later.
    static func outcome(of error: any Error) -> SummaryOutcome {
        if #available(macOS 27, *), let error = error as? LanguageModelError {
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
