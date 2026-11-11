import Foundation
import Synchronization
import Testing

@testable import MarkneatKit

@MainActor
struct AppSettingsTests {
    @Test
    func decodingFallsBackFieldByField() throws {
        let json = #"{"checksSpelling":"yes","checksGrammar":true,"textSize":500,"editedAt":{"textSize":0,"fromTheFuture":1}}"#
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))

        #expect(settings.checksSpelling)
        #expect(settings.checksGrammar)
        #expect(!settings.showsAllFiles)
        #expect(settings.textSize == AppSettings.textSizeRange.upperBound)
        #expect(settings.editedAt == [.textSize: Date(timeIntervalSinceReferenceDate: 0)])
    }

    @Test
    func storeStampsOnlyTheFieldsAChangeTouched() {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let clock = Mutex(Date(timeIntervalSince1970: 1_000))
        let store = SettingsStore(defaults: profile.settingsDefaults) { clock.withLock { $0 } }

        store.update { $0.checksGrammar = true }
        clock.withLock { $0 = Date(timeIntervalSince1970: 2_000) }
        store.update { settings in
            settings.checksGrammar = true
            settings.textSize = 18
        }
        store.update { $0.textSize = 18 }

        let reloaded = SettingsStore(defaults: profile.settingsDefaults).settings
        #expect(reloaded.checksGrammar)
        #expect(reloaded.textSize == 18)
        #expect(reloaded.editedAt == [.checksGrammar: Date(timeIntervalSince1970: 1_000), .textSize: Date(timeIntervalSince1970: 2_000)])
    }

    @Test
    func mergingKeepsTheLatestEditOfEachSharedField() {
        var local = AppSettings()
        local.checksSpelling = false
        local.textSize = 20
        local.editedAt = [.checksSpelling: Date(timeIntervalSince1970: 200), .textSize: Date(timeIntervalSince1970: 100)]
        var remote = AppSettings()
        remote.checksSpelling = true
        remote.showsAllFiles = true
        remote.textSize = 12
        remote.editedAt = [
            .checksSpelling: Date(timeIntervalSince1970: 100),
            .showsAllFiles: Date(timeIntervalSince1970: 300),
            .textSize: Date(timeIntervalSince1970: 300)
        ]

        let merged = local.merging(remote)
        #expect(!merged.checksSpelling)
        #expect(merged.showsAllFiles)
        #expect(merged.textSize == 20)
        #expect(merged.editedAt[.showsAllFiles] == Date(timeIntervalSince1970: 300))
        #expect(merged.editedAt[.textSize] == Date(timeIntervalSince1970: 100))
    }
}
