import Foundation
import FoundationModels
import MarkneatKit
@testable import MarkneatUI
import Testing

@testable import Markneat

/// How the on-device model's answers and errors become a row's line.
struct SystemModelSummarizerTests {
    @Test
    func anAnswerIsItsFirstLineUnquoted() {
        let quoted = SystemModelSummarizer.outcome(of: "\"Plans for a June trip to Kyoto.\"\nMore.", language: nil)
        #expect(quoted == .summary("Plans for a June trip to Kyoto."))
        #expect(SystemModelSummarizer.outcome(of: "「紅蓮華」のギターソロを練習中。", language: nil) == .summary("「紅蓮華」のギターソロを練習中。"))
        #expect(SystemModelSummarizer.outcome(of: "Lyrics to “Yesterday”", language: nil) == .summary("Lyrics to “Yesterday”"))
        #expect(SystemModelSummarizer.outcome(of: "「進撃の巨人」と「鬼滅の刃」", language: nil) == .summary("「進撃の巨人」と「鬼滅の刃」"))
        #expect(SystemModelSummarizer.outcome(of: "‘Dune’ and ‘Arrival’", language: nil) == .summary("‘Dune’ and ‘Arrival’"))
        #expect(SystemModelSummarizer.outcome(of: "'Dune' and 'Arrival'", language: nil) == .summary("'Dune' and 'Arrival'"))
        #expect(SystemModelSummarizer.outcome(of: "「京都旅行の計画」", language: nil) == .summary("京都旅行の計画"))
        #expect(SystemModelSummarizer.outcome(of: "'Plans for Mia's party'", language: nil) == .summary("Plans for Mia's party"))
        #expect(SystemModelSummarizer.outcome(of: "‘Mom’s lasagna recipe’", language: nil) == .summary("Mom’s lasagna recipe"))
        #expect(SystemModelSummarizer.outcome(of: "“Notes from the Oslo offsite”", language: nil) == .summary("Notes from the Oslo offsite"))
        #expect(SystemModelSummarizer.outcome(of: "This note is about a ski trip to Tyrol.", language: nil) == .summary("A ski trip to Tyrol."))
        #expect(SystemModelSummarizer.outcome(of: "This note is about iPhone repairs.", language: nil) == .summary("iPhone repairs."))
        #expect(SystemModelSummarizer.outcome(of: "This note is about macOS tips.", language: nil) == .summary("macOS tips."))
        #expect(SystemModelSummarizer.outcome(of: "  \n", language: nil) == .declined)
        #expect(SystemModelSummarizer.outcome(of: "I'm sorry, but I can't help with that.", language: nil) == .declined)
    }

    /// The lead names the note's language, which keeps the answer in it.
    @Test
    func thePromptNamesTheNotesLanguage() {
        func prompt(_ text: String, _ preferred: [String]) -> String {
            SystemModelSummarizer.prompt(for: text, in: SystemModelSummarizer.namedLanguage(of: text, preferred: preferred))
        }
        let german = "Wir fahren im Februar nach Tirol, um Ski zu fahren. Die Hütte ist ab dem zwölften gebucht."
        #expect(prompt(german, ["en-US", "de-DE"]).hasPrefix("Describe this note, in German:\n<note>\n"))
        #expect(prompt(german, ["en-US"]).hasPrefix("Describe this note:\n"))
        let guests = "Guest list\n- Maria\n- José\n- Carmen\n- Luis"
        #expect(prompt(guests, ["en-US", "es-ES"]).hasPrefix("Describe this note:\n"))
        #expect(prompt(guests, ["es-ES", "ja-JP"]).hasPrefix("Describe this note, in Spanish:\n"))
        let japanese = "毎朝三十分、ポッドキャストを聞いて単語を覚える。週末は映画を字幕なしで見る。"
        #expect(prompt(japanese, ["en-US"]).hasPrefix("Describe this note, in Japanese:\n"))
        #expect(prompt("", ["en-US"]).hasPrefix("Describe this note:\n<note>\n"))
    }

    @Test
    func aLowercaseLineIsCapitalized() {
        #expect(SystemModelSummarizer.outcome(of: "what we need, and who buys it", language: nil) == .summary("What we need, and who buys it"))
        #expect(SystemModelSummarizer.outcome(of: "iPad setup for the kids", language: nil) == .summary("iPad setup for the kids"))
        #expect(SystemModelSummarizer.outcome(of: "mid-June flights to Oslo", language: nil) == .summary("Mid-June flights to Oslo"))
        let names = SystemModelSummarizer.outcome(of: "invitations for Ayşe, Mehmet, Çağla, and Gökhan", language: nil)
        #expect(names == .summary("Invitations for Ayşe, Mehmet, Çağla, and Gökhan"))
        #expect(SystemModelSummarizer.outcome(of: "ilk taslak ve bütçe", language: .turkish) == .summary("İlk taslak ve bütçe"))
        #expect(SystemModelSummarizer.outcome(of: "i'm sorry, I can't summarize this.", language: .turkish) == .declined)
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
