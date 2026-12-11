import Foundation

@testable import MarkneatKit

/// The server's clock and change counter, one for every account's database, so changes across them order as one.
@MainActor
final class SyncTestTimeline {
    var time = Date(timeIntervalSince1970: 1_000_000)
    var sequence = 0
}

/// iCloud for several accounts: each a `SyncTestCloud`, its private database, and each named to the others by its owner
/// name (`SyncTestCloud.ownerName`), as shared zones are.
@MainActor
final class SyncTestServer {
    let timeline = SyncTestTimeline()
    private(set) var clouds: [String: SyncTestCloud] = [:]

    /// `account`'s database, made on first use.
    func cloud(for account: String) -> SyncTestCloud {
        if let cloud = clouds[account] {
            return cloud
        }
        let cloud = SyncTestCloud(account: account, timeline: timeline)
        clouds[account] = cloud
        return cloud
    }

    /// The database whose zones a shared zone's owner names.
    func cloud(owner: String) -> SyncTestCloud? {
        clouds.values.first { $0.ownerName == owner }
    }
}

extension SyncTestCloud {
    /// How CloudKit names this account as the owner of a zone it shares.
    var ownerName: String {
        Self.userRecordName(of: account ?? "")
    }

    /// How CloudKit names an account's user record.
    static func userRecordName(of account: String) -> String {
        "_" + account
    }

    /// The name the account's Apple Account gives its person.
    var userName: String? {
        account.map(Self.userName)
    }

    static func userName(of account: String) -> String {
        "\(account.capitalized) Appleseed"
    }
}
