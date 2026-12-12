#if DEBUG
import Foundation
import MarkneatKit

/// A debug launch as another Mac, for trying iCloud sync with one, read from the launch argument `-SyncDevice <n>` (2
/// or more), which `scripts/desktop/run.sh --device <n>` passes to a second copy of the dev build. It runs over storage
/// of its own (`AppStorageProfile.device(_:)`), and other Macs name its conflict copies "<Mac> (<n>)", so it syncs with
/// the first copy as another Mac would, through the same container and entitlements (`DEVELOPMENT.md`, iCloud).
struct SyncDevice: Equatable {
    /// The launch argument; `scripts/desktop/run.sh` writes it too (`SyncDeviceTests`).
    static let flag = "-SyncDevice"

    let number: Int

    /// `nil` for an ordinary launch. Read once, as the app's services are made.
    static let current = SyncDevice(arguments: ProcessInfo.processInfo.arguments)

    init?(arguments: [String]) {
        guard let index = arguments.firstIndex(of: Self.flag) else {
            return nil
        }
        // Never fall back to an ordinary launch: two copies over one storage act as one device, each taking the other's
        // changes for its own.
        guard index + 1 < arguments.endIndex, let number = Self.number(arguments[index + 1]) else {
            fatalError("\(Self.flag) takes a device number from 2 to 9999.")
        }
        self.number = number
    }

    /// The device `text` names: 2 to 9999, written as `run.sh` takes it, so `02` never runs beside `2` over one storage.
    static func number(_ text: String) -> Int? {
        guard let number = Int(text), (2...9999).contains(number), String(number) == text else {
            return nil
        }
        return number
    }

    /// What follows the Mac's name in conflict copies of this device's versions.
    var deviceNameSuffix: String {
        " (\(number))"
    }

    /// The app's services over this device's storage.
    @MainActor
    func makeServices(system: any MacSystem = LiveSystem()) -> MacServices {
        let profile = AppStorageProfile.device(number)
        // Answered here, it would change the default Markdown app for the whole Mac, the first copy's too.
        profile.preferences.set(true, forKey: DefaultAppPrompt.askedKey)
        return MacServices(profile: profile, system: system, deviceNameSuffix: deviceNameSuffix)
    }
}
#endif
