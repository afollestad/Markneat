import Foundation
import LocalAuthentication
import MarkneatKit
import Observation

/// One place that asks for a notes password: over a locked note, or before something that needs the notes unlocked.
@MainActor
@Observable
package final class NotesUnlockModel {
    package var password = ""
    /// Why the last try opened nothing.
    package private(set) var failure: String?
    package private(set) var isUnlocking = false
    /// Whether another person shares the note, whose password it's under. Asked each time: sync may tell only later.
    @ObservationIgnored private let receives: () -> Bool
    @ObservationIgnored private let notes: NotesLockService

    package init(notes: NotesLockService, isReceived: @escaping () -> Bool = { false }) {
        self.notes = notes
        receives = isReceived
    }

    private var isReceived: Bool {
        receives()
    }

    package var prompt: String {
        if isReceived {
            "Enter the notes password of the person who shares it."
        } else if notes.hasPassword {
            "Enter your notes password to open it."
        } else {
            "Enter the password it was locked with."
        }
    }

    /// The account's own, which says nothing of another person's password.
    package var hint: String? {
        isReceived ? nil : notes.hint
    }

    package var opensWithDevice: Bool {
        notes.opensWithDevice
    }

    package var deviceCheck: DeviceCheck {
        notes.deviceCheck
    }

    package var canUnlock: Bool {
        !password.isEmpty && !isUnlocking
    }

    /// Tries what's typed on `note`, or on the account's notes alone; whether it opened.
    package func unlock(_ note: URL?) async -> Bool {
        guard canUnlock else {
            return false
        }
        let typed = password
        return await attempt(on: note, wrong: "That password isn't right.") { try await self.notes.unlock(typed, for: note) }
    }

    /// Tries the device's check, shown with `reason`.
    package func unlockWithDevice(_ note: URL?, reason: String) async -> Bool {
        guard !isUnlocking else {
            return false
        }
        return await attempt(on: note, wrong: isReceived ? prompt : "Enter the password: it was set or changed on another device.") {
            try await self.notes.unlockWithDevice(for: note, reason: reason)
        }
    }

    private func attempt(on note: URL?, wrong: String, _ unlock: () async throws -> NotesLockService.Unlocking) async -> Bool {
        isUnlocking = true
        failure = nil
        defer { isUnlocking = false }
        do {
            switch try await unlock() {
            case .opened:
                password = ""
                return true
            case .otherPassword:
                password = ""
                failure = if note == nil {
                    "That's an earlier password. Enter the one you use now."
                } else if isReceived {
                    "That opened your own notes. " + prompt
                } else {
                    "That opened your other notes, but this one is under another password."
                }
            case .wrong:
                failure = wrong
            }
        } catch {
            failure = Self.describe(error)
        }
        return false
    }

    /// `nil` for a device's check the person cancelled.
    static func describe(_ error: any Error) -> String? {
        if let code = (error as? LAError)?.code, [.userCancel, .appCancel, .systemCancel, .userFallback].contains(code) {
            return nil
        }
        return error.localizedDescription
    }
}
