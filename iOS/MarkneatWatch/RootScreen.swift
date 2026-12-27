import MarkneatAppCore
import SwiftUI

/// The workspace shown, and the questions and links the app hands the watch's screens.
struct RootScreen: View {
    let watch: WatchServices
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase

    var body: some View {
        let system = watch.system
        Group {
            if let browser = watch.browsing.browser {
                BrowserScreen(browser: browser, browsing: watch.browsing, services: watch.services)
                    .id(browser.workspace)
            } else {
                ProgressView()
            }
        }
        .onChange(of: phase, initial: true) { watch.browsing.start(isActive: phase == .active) }
        // A sheet rather than an alert: SwiftUI replaces a sheet as its item changes, but drops an alert presented while
        // the one before is still going away, as the next question in a queue would be.
        .sheet(item: Binding(get: { system.question }, set: { _ in })) { question in
            QuestionSheet(question: question) { system.answer(question, with: $0) }
        }
        .onChange(of: system.link) {
            if let link = system.link {
                system.link = nil
                openURL(link)
            }
        }
    }
}
