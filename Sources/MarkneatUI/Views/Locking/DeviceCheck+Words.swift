import LocalAuthentication
import MarkneatAppCore

extension DeviceCheck {
    /// This device's, asked afresh: one can be set up, or turned off for the app, at any time.
    package static var current: DeviceCheck {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else {
            return .passcode
        }
        return switch context.biometryType {
        case .touchID: .touchID
        case .faceID: .faceID
        case .opticID: .opticID
        default: .passcode
        }
    }

    var title: String {
        switch self {
        case .touchID: "Touch ID"
        case .faceID: "Face ID"
        case .opticID: "Optic ID"
        case .passcode: PlatformWords.passcode
        }
    }

    /// As a button names it.
    var actionTitle: String {
        self == .passcode ? PlatformWords.passcodeAction : title
    }

    /// As it reads after "with".
    var phrase: String {
        self == .passcode ? "your \(title)" : title
    }

    var symbolName: String {
        switch self {
        case .touchID: "touchid"
        case .faceID: "faceid"
        case .opticID: "opticid"
        case .passcode: "key"
        }
    }
}
