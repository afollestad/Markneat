import LocalAuthentication
import MarkneatKit
import Security
import Synchronization

/// Where a device keeps the notes' keys, so Touch ID, Face ID or its passcode opens them in place of the password.
nonisolated package protocol NoteKeychain: Sendable {
    /// Whether it holds any, told without asking the person.
    func holdsKeys() async -> Bool
    /// Whether it holds the key made with `parameters`, told as `holdsKeys()` is.
    func holdsKey(for parameters: NoteKeyParameters) async -> Bool
    /// Keeps `keys` beside those it has; `false` when this device can't, having no passcode, or the build no entitlement.
    func save(_ keys: [NoteKey]) async -> Bool
    /// The keys, once the person passes the device's check, shown with `reason`. Throws when they don't.
    func load(reason: String) async throws -> [NoteKey]
    func removeAll() async
    /// The device's check alone; `false` when it has none. Throws when the person doesn't pass.
    func confirm(reason: String) async throws -> Bool
}

/// The system's Keychain. Its items stay on the device, out of backups, and go with its passcode.
nonisolated package struct DeviceNoteKeychain: NoteKeychain {
    private let service: String

    /// `service` tells one storage profile's keys from another's (`AppStorageProfile.keychainService`).
    package init(service: String) {
        self.service = service
    }

    @concurrent
    package func holdsKeys() async -> Bool {
        holds(query())
    }

    @concurrent
    package func holdsKey(for parameters: NoteKeyParameters) async -> Bool {
        var item = query()
        item[kSecAttrAccount] = Self.account(of: parameters)
        return holds(item)
    }

    private func holds(_ item: [CFString: Any]) -> Bool {
        let context = LAContext()
        context.interactionNotAllowed = true
        var query = item
        query[kSecUseAuthenticationContext] = context
        query[kSecReturnData] = true
        let status = SecItemCopyMatching(query as CFDictionary, nil)
        return status == errSecSuccess || status == errSecInteractionNotAllowed
    }

    @concurrent
    package func save(_ keys: [NoteKey]) async -> Bool {
        guard let access = Self.access() else {
            return false
        }
        return keys.allSatisfy { key in
            var item = query()
            item[kSecAttrAccount] = Self.account(of: key.parameters)
            item[kSecAttrAccessControl] = access
            item[kSecValueData] = key.raw
            let status = SecItemAdd(item as CFDictionary, nil)
            // The same parameters are the same key's: one that opened nothing is never kept.
            return status == errSecSuccess || status == errSecDuplicateItem
        }
    }

    @concurrent
    package func load(reason: String) async throws -> [NoteKey] {
        guard let access = Self.access() else {
            return []
        }
        let context = LAContext()
        defer { context.invalidate() }
        // One check for every key, rather than one each.
        #if targetEnvironment(simulator)
        // The call below isn't there, nor does the Keychain ask.
        if context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) {
            _ = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        }
        #else
        _ = try await context.evaluateAccessControl(access, operation: .useItem, localizedReason: reason)
        #endif
        var query = query()
        query[kSecUseAuthenticationContext] = context
        query[kSecReturnAttributes] = true
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitAll
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else {
            guard status == errSecItemNotFound else {
                throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
            }
            return []
        }
        return (result as? [[CFString: Any]] ?? []).compactMap { item in
            guard let account = item[kSecAttrAccount] as? String, let parameters = Self.parameters(of: account),
                  let raw = item[kSecValueData] as? Data else {
                return nil
            }
            return NoteKey(parameters: parameters, raw: raw)
        }
    }

    @concurrent
    package func removeAll() async {
        SecItemDelete(query() as CFDictionary)
    }

    @concurrent
    package func confirm(reason: String) async throws -> Bool {
        let context = LAContext()
        defer { context.invalidate() }
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else {
            return false
        }
        return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
    }

    private func query() -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            // The Mac's other keychain has no such check; elsewhere there's only this one.
            kSecUseDataProtectionKeychain: true
        ]
    }

    private static func access() -> SecAccessControl? {
        SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .userPresence, nil)
    }

    private static func account(of parameters: NoteKeyParameters) -> String {
        "\(parameters.iterations):\(parameters.salt.base64EncodedString())"
    }

    private static func parameters(of account: String) -> NoteKeyParameters? {
        let fields = account.split(separator: ":", maxSplits: 1)
        guard fields.count == 2, let iterations = UInt32(fields[0]), let salt = Data(base64Encoded: String(fields[1])) else {
            return nil
        }
        return NoteKeyParameters(salt: salt, iterations: iterations)
    }
}

/// An ephemeral profile's, which must never reach the device's own.
nonisolated package final class MemoryNoteKeychain: NoteKeychain {
    private struct State {
        var keys: [NoteKeyParameters: NoteKey] = [:]
        var isAvailable = true
        var refuses = false
        var whileConfirming: @Sendable () async -> Void = {}
    }

    private let state = Mutex(State())

    package init() {}

    /// As on a device with a passcode, or without.
    package var isAvailable: Bool {
        get { state.withLock { $0.isAvailable } }
        set { state.withLock { $0.isAvailable = newValue } }
    }

    /// Whether the person fails or cancels the device's check.
    package var refuses: Bool {
        get { state.withLock { $0.refuses } }
        set { state.withLock { $0.refuses = newValue } }
    }

    /// What happens around the person while the device's check shows.
    package var whileConfirming: @Sendable () async -> Void {
        get { state.withLock { $0.whileConfirming } }
        set { state.withLock { $0.whileConfirming = newValue } }
    }

    package func holdsKeys() async -> Bool {
        state.withLock { !$0.keys.isEmpty }
    }

    package func holdsKey(for parameters: NoteKeyParameters) async -> Bool {
        state.withLock { $0.keys[parameters] != nil }
    }

    package func save(_ keys: [NoteKey]) async -> Bool {
        state.withLock { state in
            guard state.isAvailable else {
                return false
            }
            keys.forEach { state.keys[$0.parameters] = $0 }
            return true
        }
    }

    package func load(reason: String) async throws -> [NoteKey] {
        await whileConfirming()
        return try state.withLock { state in
            guard !state.refuses else {
                throw LAError(.userCancel)
            }
            return Array(state.keys.values)
        }
    }

    package func removeAll() async {
        state.withLock { $0.keys = [:] }
    }

    package func confirm(reason: String) async throws -> Bool {
        await whileConfirming()
        return try state.withLock { state in
            guard !state.refuses else {
                throw LAError(.userCancel)
            }
            return state.isAvailable
        }
    }
}
