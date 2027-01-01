import AppKit
import Foundation
@testable import MarkneatAppCore
@testable import MarkneatUI
import Observation
import UniformTypeIdentifiers
@testable import MarkneatKit
import MarkneatKitMac
import MarkneatEditorCore
import MarkneatTestSupport

@testable import Markneat

/// Stands in for Finder, the Open panel, Launch Services, and alerts: records what the app asked for, and answers as
/// a test sets it to.
@MainActor
final class FakeSystem: MacSystem {
    var revealed: [[URL]] = []
    var opened: [URL] = []
    var openedICloudSettings = 0
    var itemsToOpen: [URL] = []
    var isDefaultMarkdownApp = false
    var madeDefault = false
    /// What making Markneat the default throws, if anything; otherwise it becomes the default.
    var makeDefaultError: (any Error)?
    var answersBecomeDefault = false
    /// How many times becoming the default was asked about, and what was said about it after.
    var becomeDefaultQuestions = 0
    var defaultAppNotices: [String] = []
    /// Answers for each question about a closed window's unsaved edits, in order; `false` once they run out.
    var orphanAnswers: [Bool] = []
    var orphanSituations: [UnsavedEditsSituation] = []
    var answersQuitAnyway = true

    func reveal(_ urls: [URL]) {
        revealed.append(urls)
    }

    func openExternally(_ url: URL) {
        opened.append(url)
    }

    var deviceCheck = DeviceCheck.touchID

    func openICloudSettings() {
        openedICloudSettings += 1
    }

    var opensFilesAlone = false

    func chooseItemsToOpen() async -> [URL] {
        itemsToOpen
    }

    var previewsFiles = false
    var openedFiles: [URL] { shown.files }

    func openFile(_ url: URL, in window: NSWindow?) async {
        shown.files.append(url)
    }

    var editorsBeep = true
    private let shown = Shown()
    /// The titles of the notices shown over a window, their details, and what holds each open.
    var windowNotices: [String] { shown.titles }
    private(set) var windowNoticeDetails: [String] = []
    var whileShowingWindowNotice: (@MainActor () async -> Void)?

    func showNotice(_ message: String, detail: String, in window: NSWindow?) async {
        windowNoticeDetails.append(detail)
        shown.titles.append(message)
        await whileShowingWindowNotice?()
    }

    func chooseImages() async -> ChosenImages {
        ChosenImages(files: [])
    }

    /// Each canvas asked for, and what the person draws on it; `nil` cancels.
    var sketchRequests: [(editing: SketchFile?, width: CGFloat)] = []
    var drawsSketch: SketchFile?

    func drawSketch(editing: SketchFile?, width: CGFloat, in window: NSWindow?) async -> SketchFile? {
        sketchRequests.append((editing, width))
        await whileSketching?()
        return drawsSketch
    }

    /// What holds the canvas open, and how many times the app ended one itself.
    var whileSketching: (@MainActor () async -> Void)?
    var onFinishSketch: (@MainActor () -> Void)?

    var openSketch: SketchFile?

    func openSketch(in window: NSWindow?) -> SketchFile? { openSketch }

    func finishSketch(in window: NSWindow?) {
        onFinishSketch?()
    }

    var endedPrints = 0

    func endPrint(in window: NSWindow?) {
        endedPrints += 1
    }

    /// The folder Import Folder… picks, and the one Export Workspace… puts its copy in; `nil` cancels.
    var folderToImport: URL?
    var exportFolder: URL?

    func chooseFolderToImport(in window: NSWindow?) async -> URL? {
        folderToImport
    }

    func exportFolder(of name: String, in window: NSWindow?, write: (URL) async -> Bool) async {
        if let exportFolder {
            _ = await write(exportFolder)
        }
    }

    /// Where an export goes, or `nil` to cancel it, how many times that was asked, and the print operations run, which
    /// save PDFs without a panel.
    var exportDestination: URL?
    var exportDestinationQuestions = 0
    /// What happens while the person picks where an export goes, as another file opening from Finder.
    var whileChoosingExportDestination: (@MainActor () async -> Void)?
    var printOperations: [NSPrintOperation] = []

    func exportFile(suggestedName: String, type: UTType, in window: NSWindow?, write: (URL) async -> Bool) async {
        exportDestinationQuestions += 1
        await whileChoosingExportDestination?()
        if let exportDestination {
            _ = await write(exportDestination)
        }
    }

    func run(_ operation: NSPrintOperation, in window: NSWindow?) async -> Bool {
        printOperations.append(operation)
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false
        return operation.printInfo.jobDisposition == .save && operation.run()
    }

    func runPageSetup(_ info: NSPrintInfo, in window: NSWindow?) async {}

    func makeDefaultMarkdownApp() async throws {
        madeDefault = true
        if let makeDefaultError {
            throw makeDefaultError
        }
        isDefaultMarkdownApp = true
    }

    func askToBecomeDefaultMarkdownApp() -> Bool {
        becomeDefaultQuestions += 1
        return answersBecomeDefault
    }

    func showAlreadyDefaultMarkdownApp() {
        defaultAppNotices.append("already")
    }

    func showDefaultMarkdownAppFailure(reason: String) {
        defaultAppNotices.append("failed: \(reason)")
    }

    func askAboutOrphanedEdits(fileName: String, situation: UnsavedEditsSituation) async -> Bool {
        orphanSituations.append(situation)
        return orphanAnswers.isEmpty ? false : orphanAnswers.removeFirst()
    }

    /// How many times quitting over unsaved edits was asked about.
    var quitConfirmations = 0

    func confirmQuitLosingEdits(fileNames: [String]) -> Bool {
        quitConfirmations += 1
        return answersQuitAnyway
    }

    /// The versions a restart to update was offered for, and the answer.
    var restartOffers: [String] = []
    var answersRestartToUpdate = false

    func askToRestartForUpdate(version: String) -> Bool {
        restartOffers.append(version)
        return answersRestartToUpdate
    }

    let stopSharing = StopSharingAsked()

    func askToStopSharing(_ message: String, detail: String) async -> Bool {
        stopSharing.questions.append(StopSharingAsked.Question(message: message, detail: detail))
        stopSharing.whileAsking?()
        return stopSharing.answer
    }

    /// A share sheet shown, with what it offers beside macOS's own and how the person picks one.
    struct SharingPickerShown {
        let item: NSItemProvider
        let extras: [SharingExtra]
        let chose: (SharingExtra) -> Void
    }

    var sharingPickers: [SharingPickerShown] = []

    func showSharingPicker(
        _ item: NSItemProvider,
        extras: [SharingExtra],
        in window: NSWindow?,
        anchor: SharingAnchor?,
        chose: @escaping (SharingExtra) -> Void
    ) {
        sharingPickers.append(SharingPickerShown(item: item, extras: extras, chose: chose))
    }

    /// Where a shared note was asked to go: the names offered, the one suggested, and whether choosing turns sync on.
    struct WorkspaceQuestion: Equatable {
        let title: String?
        let offered: [String]
        let suggested: WorkspaceID
        let turningOnSync: Bool
    }

    var workspaceQuestions: [WorkspaceQuestion] = []
    /// The workspace the person picks, by name; `nil` cancels.
    var choosesWorkspace: String?

    func chooseWorkspace(
        forSharedNote title: String?,
        among workspaces: [InternalWorkspace],
        suggested: WorkspaceID,
        turningOnSync: Bool,
        in window: NSWindow?
    ) async -> WorkspaceID? {
        workspaceQuestions.append(
            WorkspaceQuestion(title: title, offered: workspaces.map(\.name), suggested: suggested, turningOnSync: turningOnSync)
        )
        return workspaces.first { $0.name == choosesWorkspace }?.id
    }

    var notices: [String] = []

    func showNotice(_ message: String, detail: String) {
        notices.append(message + " " + detail)
    }

    /// A wait shown, with how the person cancels it and whether it has ended.
    final class WaitShown {
        let message: String
        let cancel: () -> Void
        var hasEnded = false

        init(message: String, cancel: @escaping () -> Void) {
            self.message = message
            self.cancel = cancel
        }
    }

    var waits: [WaitShown] = []
    /// Hears each wait as it's shown.
    var showsWait: ((WaitShown) -> Void)?

    func showWait(_ message: String, in window: NSWindow?, cancel: @escaping () -> Void) -> () -> Void {
        let wait = WaitShown(message: message, cancel: cancel)
        waits.append(wait)
        showsWait?(wait)
        return { wait.hasEnded = true }
    }
}

/// App services over a temporary profile, a fake system, and a manual clock, with folder watching off. Pair with
/// `cleanUp()`.
@MainActor
struct TestApp {
    let profile = AppStorageProfile.test()
    let system = FakeSystem()
    let clock = ManualClock()
    let tagClock = ManualClock()
    let mac: MacServices
    /// Every workspace the router asked SwiftUI to open a window for.
    let opened = OpenedWindows()
    /// Where a test says the installed fonts changed, rather than to the whole process.
    let fontChanges = NotificationCenter()

    /// `updates` stands in for the updater, which is otherwise an offline one (`AppUpdateStubs`), and holds its install
    /// helper in `updateHelper`.
    init(
        updates: AppUpdateManager? = nil,
        updateHelper: PendingUpdateHelper = PendingUpdateHelper(),
        summarizer: any DocumentSummarizer = UnavailableSummarizer(),
        monitorFactory: @escaping WorkspaceChangeMonitorFactory = { _, _ in nil },
        companionApp: CompanionApp? = nil,
        storage: (any DocumentStorage)? = nil,
        conflictVersions: any ConflictVersionSource = SystemConflictVersions(),
        trash: (any FileTrashing)? = nil
    ) {
        mac = MacServices(
            profile: profile,
            system: system,
            clock: clock,
            tagClock: tagClock,
            storage: storage,
            conflictVersions: conflictVersions,
            trash: trash,
            monitorFactory: monitorFactory,
            updates: updates,
            updateHelper: updateHelper,
            fontChanges: fontChanges,
            summarizer: summarizer,
            companionApp: companionApp
        )
        services.router.attach { [opened] workspace in opened.workspaces.append(workspace) }
    }

    var services: AppServices {
        mac.services
    }

    var editor: EditorServices {
        mac.editor
    }

    func cleanUp() {
        profile.cleanUp()
    }

    /// A second launch over the same storage, whose workspaces and pins can't be read till `unlockDevice()`.
    func launchedBeforeFirstUnlock() throws -> MacServices {
        try setMode(0o000)
        return MacServices(
            profile: profile, system: system, monitorFactory: { _, _ in nil }, summarizer: UnavailableSummarizer(), companionApp: nil
        )
    }

    func unlockDevice() throws {
        try setMode(0o600)
    }

    private func setMode(_ mode: Int) throws {
        for file in [profile.workspaceRegistryURL, profile.workspaceStateURL] {
            try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: file.path)
        }
    }

    /// A window model for `workspace`, activated and loaded, as a window that just appeared. In source mode unless
    /// `sourceMode` is false: most tests type, and only source mode loads the text to type into.
    func window(_ workspace: WorkspaceRef, sourceMode: Bool = true) async -> WorkspaceWindowModel {
        services.workspaceState.update(workspace) { $0.showsSource = sourceMode }
        let model = WorkspaceWindowModel(workspace: workspace, services: services, editor: editor)
        await model.activate()?.value
        return model
    }
}

@MainActor
final class OpenedWindows {
    var workspaces: [WorkspaceRef] = []
}

/// Counts the changes to whatever `read` reads, as a view reading the same would be redrawn for them: each change
/// counts as it's made, and the count follows again on the main actor's next turn.
@MainActor
final class ObservedChanges {
    private(set) var count = 0
    private let read: @MainActor () -> Void

    init(_ read: @escaping @MainActor () -> Void) {
        self.read = read
        follow()
    }

    private func follow() {
        withObservationTracking(read) { [weak self] in
            MainActor.assumeIsolated { self?.count += 1 }
            Task { @MainActor in self?.follow() }
        }
    }
}

extension WorkspaceWindowModel {
    /// Reads the summaries of the rows the sidebar lists, as their rows showing would.
    func readSummaries() async {
        let watches = watchSummaries()
        await services.summaries.settled()
        watches.forEach { $0.end() }
    }

    /// Watches the summaries of the rows the sidebar lists until the returned watches end.
    func watchSummaries() -> [SummaryWatch] {
        var watches: [SummaryWatch] = []
        func watch(_ folder: String) {
            for node in children(of: folder) {
                if node.kind == .folder, isExpanded(node.relativePath) {
                    watch(node.relativePath)
                } else if let summary = summary(for: node) {
                    watches.append(services.summaries.beginWatching(summary))
                }
            }
        }
        watch("")
        return watches
    }
}

/// The stop-sharing questions asked, observed so a test can wait for one, and the answer each gets.
@MainActor
@Observable
final class StopSharingAsked {
    struct Question: Equatable {
        let message: String
        let detail: String
    }

    var questions: [Question] = []
    var answer = false
    /// What happens while an alert is up, as a modal run loop goes on.
    @ObservationIgnored var whileAsking: (() -> Void)?
}

/// Observed, as `waitUntil` waits on.
@MainActor
@Observable
private final class Shown {
    var files: [URL] = []
    var titles: [String] = []
}

/// Main when a test says so: the test process's own windows never are.
final class StandInMainWindow: NSWindow {
    var isMain = false

    override var isMainWindow: Bool { isMain }
}
