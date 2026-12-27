import Foundation
import MarkneatKit
import Observation

/// Setting, changing, or replacing the account's notes password, as a form fills it in.
@MainActor
@Observable
package final class NotesPasswordModel: Identifiable {
    package enum Purpose: Sendable {
        case set
        case change
        /// In place of a forgotten one.
        case reset
    }

    package enum Field: Sendable {
        case current
        case password
        case confirmation
        case hint
    }

    package let purpose: Purpose
    package var current = ""
    package var password = ""
    package var confirmation = ""
    package var hint = ""
    package var opensWithDevice: Bool
    package private(set) var failure: String?
    /// Where to type again after `failure`; `nil` where typing won't help.
    package private(set) var failedField: Field?
    package private(set) var isSaving = false
    /// Whether the device's check turned out not to open the notes locked last, which saving again leaves as they are.
    private var leavesNotes = false
    /// What a saved change left undone, to be read before the form goes.
    package private(set) var notice: String?
    @ObservationIgnored private let notes: NotesLockService

    package init(_ purpose: Purpose, notes: NotesLockService) {
        self.purpose = purpose
        self.notes = notes
        opensWithDevice = notes.keepsForDevice
        hint = purpose == .change ? notes.hint ?? "" : ""
    }

    package var deviceCheck: DeviceCheck {
        notes.deviceCheck
    }

    /// Whether a replaced password's notes open with the new one: the device's check opens them first.
    package var carriesNotesOver: Bool {
        notes.opensWithDevice && !leavesNotes
    }

    package var canSave: Bool {
        !isSaving && !password.isEmpty && !confirmation.isEmpty && (purpose != .change || !current.isEmpty)
    }

    /// Said of the new password, which can be saved all the same.
    package var warning: String? {
        guard !password.isEmpty, PasswordStrength.isEasyToGuess(password) else {
            return nil
        }
        return "\(purpose == .set ? "This" : "The new") password is easy to guess, and anyone who gets a locked file can keep trying. "
            + "A few unrelated words make a stronger one."
    }

    /// What saving does, `check` naming the device's, as it reads after "with".
    package func explanation(confirmingWith check: String) -> String {
        switch purpose {
        case .set:
            "One password opens all your locked notes, on all your devices. Nobody can recover it: if you forget it, your "
                + "locked notes stay locked."
        case .change:
            "Your locked notes are locked again under the new password. People you share them with need it too."
        case .reset:
            carriesNotesOver
                ? "You'll confirm with \(check), so the new password also opens the notes you've already locked."
                : "The new password is for notes you lock from now on. Notes already locked still need the old one, "
                + "unless they're unlocked now and you confirm with \(check)."
        }
    }

    package var action: String {
        purpose == .change ? "Change Password" : "Set Password"
    }

    /// Saves the password; whether the form is done with. `reason` is shown with the device's check, which a reset may ask.
    package func save(reason: String) async -> Bool {
        guard canSave else {
            return false
        }
        guard password == confirmation else {
            failure = "The passwords don't match."
            failedField = .confirmation
            return false
        }
        let hint = hint.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !hint.localizedCaseInsensitiveContains(password) else {
            failure = "The hint can't contain the password: it's kept where anyone at your devices can read it."
            failedField = .hint
            return false
        }
        isSaving = true
        failure = nil
        failedField = nil
        defer { isSaving = false }
        do {
            return try await save(hint: hint.isEmpty ? nil : hint, reason: reason)
        } catch {
            failure = NotesUnlockModel.describe(error)
            return false
        }
    }

    /// What to say of the files a changed password left as they were.
    static func notice(of left: LockedFiles.Left) -> String? {
        var said: [String] = []
        if !left.failed.isEmpty {
            let isOne = left.failed.count == 1
            said.append("\(isOne ? "One file" : "\(left.failed.count) files") couldn't be locked again under the new password, which opens "
                + "\(isOne ? "it" : "them") all the same. So does the password \(isOne ? "it was" : "they were") locked with. "
                + "Markneat tries again the next time you unlock your notes on this device.")
        }
        if !left.evicted.isEmpty {
            let isOne = left.evicted.count == 1
            said.append("\(isOne ? "One file" : "\(left.evicted.count) files") couldn't be checked, not being downloaded here. An earlier "
                + "password still opens \(isOne ? "it if it's" : "any that are") locked, until \(isOne ? "it's" : "they're") downloaded and you "
                + "unlock your notes on this device again.")
        }
        if !left.folders.isEmpty {
            let names = left.folders.map { "“\($0.lastPathComponent)”" }.formatted(.list(type: .and))
            said.append("Not every file in \(names) could be read. An earlier password still opens any left locked there, until Markneat can "
                + "read them all and you unlock your notes on this device again.")
        }
        return said.isEmpty ? nil : said.joined(separator: " ")
    }

    private func save(hint: String?, reason: String) async throws -> Bool {
        switch purpose {
        case .set:
            // Another device's arrived meanwhile, which this would replace as if it were forgotten.
            guard !notes.hasPassword else {
                failure = "Another of your devices set a notes password already. Cancel, then use that one."
                return false
            }
            try await notes.setPassword(password, hint: hint)
        case .reset:
            do {
                try await notes.resetPassword(password, hint: hint, reason: reason, leavingNotes: leavesNotes)
            } catch NotesLockService.LockingError.earlierKeys {
                leavesNotes = true
                throw NotesLockService.LockingError.earlierKeys
            }
        case .change:
            guard let left = try await notes.changePassword(from: current, to: password, hint: hint) else {
                failure = "The current password isn't right."
                failedField = .current
                return false
            }
            notice = Self.notice(of: left)
            guard notice == nil else {
                return false
            }
        }
        if purpose != .change, opensWithDevice != notes.keepsForDevice {
            await notes.setOpensWithDevice(opensWithDevice)
        }
        return true
    }
}
