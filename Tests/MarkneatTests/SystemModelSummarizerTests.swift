import Foundation
import FoundationModels
import MarkneatKit
import Testing

@testable import Markneat

/// How the on-device model's answers and errors become a row's line.
struct SystemModelSummarizerTests {
    @Test
    func anAnswerIsItsFirstLineUnquoted() {
        #expect(SystemModelSummarizer.outcome(of: "\"Plans for a June trip to Kyoto.\"\nMore.") == .summary("Plans for a June trip to Kyoto."))
        #expect(SystemModelSummarizer.outcome(of: "This note is about a ski trip to Tyrol.") == .summary("A ski trip to Tyrol."))
        #expect(SystemModelSummarizer.outcome(of: "This note is about iPhone repairs.") == .summary("iPhone repairs."))
        #expect(SystemModelSummarizer.outcome(of: "This note is about macOS tips.") == .summary("macOS tips."))
        #expect(SystemModelSummarizer.outcome(of: "  \n") == .declined)
        #expect(SystemModelSummarizer.outcome(of: "I'm sorry, but I can't help with that.") == .declined)
    }

    /// The lead names the note's language, which keeps the answer in it.
    @Test
    func thePromptNamesTheNotesLanguage() {
        let german = "Wir fahren im Februar nach Tirol, um Ski zu fahren. Die Hütte ist ab dem zwölften gebucht."
        #expect(SystemModelSummarizer.prompt(for: german, preferred: ["en-US", "de-DE"]).hasPrefix("Describe this note, in German:\n<note>\n"))
        #expect(SystemModelSummarizer.prompt(for: german, preferred: ["en-US"]).hasPrefix("Describe this note:\n"))
        let guests = "Guest list\n- Maria\n- José\n- Carmen\n- Luis"
        #expect(SystemModelSummarizer.prompt(for: guests, preferred: ["en-US", "es-ES"]).hasPrefix("Describe this note:\n"))
        #expect(SystemModelSummarizer.prompt(for: guests, preferred: ["es-ES", "ja-JP"]).hasPrefix("Describe this note, in Spanish:\n"))
        let japanese = "毎朝三十分、ポッドキャストを聞いて単語を覚える。週末は映画を字幕なしで見る。"
        #expect(SystemModelSummarizer.prompt(for: japanese, preferred: ["en-US"]).hasPrefix("Describe this note, in Japanese:\n"))
        #expect(SystemModelSummarizer.prompt(for: "").hasPrefix("Describe this note:\n<note>\n"))
    }

    /// Errors this text would meet again are final; the rest are tried later.
    @Test
    func errorsThatWouldRecurAreFinal() {
        let context = LanguageModelSession.GenerationError.Context(debugDescription: "")
        #expect(SystemModelSummarizer.outcome(of: LanguageModelSession.GenerationError.guardrailViolation(context)) == .declined)
        #expect(SystemModelSummarizer.outcome(of: LanguageModelSession.GenerationError.unsupportedLanguageOrLocale(context)) == .declined)
        #expect(SystemModelSummarizer.outcome(of: LanguageModelSession.GenerationError.rateLimited(context)) == .rateLimited(retryAfter: nil))
        #expect(SystemModelSummarizer.outcome(of: CancellationError()) == .unavailable)
    }

    @Test
    func aRateLimitSaysWhenItEnds() throws {
        guard #available(macOS 27, *) else {
            return
        }
        let limit = LanguageModelError.RateLimited(resetDate: Date(timeIntervalSinceNow: 120), debugDescription: "")
        guard case .rateLimited(let wait?) = SystemModelSummarizer.outcome(of: LanguageModelError.rateLimited(limit)) else {
            Issue.record("Not a rate limit with a wait")
            return
        }
        #expect(wait > Duration.seconds(110) && wait <= Duration.seconds(120))
    }
}
