import Foundation
import MarkneatAppCore
import MarkneatKit
import Observation
import SwiftUI

/// What the watch asks of the system: the questions and notices `RootScreen` shows, one at a time, and links it
/// opens. watchOS has no file browser, pickers, or settings to send people to.
@Observable
final class WatchSystem: AppSystem {
    /// The question showing now.
    var question: WatchQuestion? {
        questions.first
    }

    /// A link to open, which `RootScreen` hands to SwiftUI's `openURL` and clears.
    var link: URL?

    private var questions: [WatchQuestion] = []

    func answer(_ question: WatchQuestion, with answer: Bool) {
        if let index = questions.firstIndex(where: { $0.id == question.id }) {
            questions.remove(at: index).reply(answer)
        }
    }

    func reveal(_ urls: [URL]) {}

    func openExternally(_ url: URL) {
        link = url
    }

    func openICloudSettings() {}

    let deviceCheck = DeviceCheck.passcode

    let opensFilesAlone = false

    func chooseItemsToOpen() async -> [URL] {
        []
    }

    func askAboutOrphanedEdits(fileName: String, situation: UnsavedEditsSituation) async -> Bool {
        var choices = situation.saveAction.map { [WatchQuestion.Choice(title: $0, role: nil, answer: true)] } ?? []
        choices.append(WatchQuestion.Choice(title: "Discard Changes", role: .destructive, answer: false))
        return await ask("Changes to “\(fileName)” haven't been saved.", detail: situation.explanation, choices)
    }

    func askToStopSharing(_ message: String, detail: String) async -> Bool {
        let choices = [
            WatchQuestion.Choice(title: "Stop Sharing", role: .destructive, answer: true),
            WatchQuestion.Choice(title: "Cancel", role: .cancel, answer: false)
        ]
        return await ask(message, detail: detail, choices)
    }

    func showNotice(_ message: String, detail: String) {
        let dismiss = WatchQuestion.Choice(title: "OK", role: .cancel, answer: true)
        questions.append(WatchQuestion(message: message, detail: detail, choices: [dismiss]) { _ in })
    }

    private func ask(_ message: String, detail: String?, _ choices: [WatchQuestion.Choice]) async -> Bool {
        await withCheckedContinuation { continuation in
            questions.append(WatchQuestion(message: message, detail: detail, choices: choices) { continuation.resume(returning: $0) })
        }
    }
}

/// A question `WatchSystem` asks, or a notice it shows.
struct WatchQuestion: Identifiable {
    struct Choice: Identifiable {
        let id = UUID()
        let title: String
        let role: ButtonRole?
        let answer: Bool
    }

    let id = UUID()
    let message: String
    let detail: String?
    let choices: [Choice]
    let reply: (Bool) -> Void
}
