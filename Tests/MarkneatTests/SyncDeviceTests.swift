#if DEBUG
import Foundation
import Testing

@testable import Markneat

/// A second copy of the dev build syncs as another Mac only when `scripts/desktop/run.sh --device` reaches it as such.
struct SyncDeviceTests {
    /// The argument `run.sh` passes names the device, which numbers its Mac name; an ordinary launch is no device.
    @Test
    func theLaunchArgumentNamesTheDevice() throws {
        let device = try #require(SyncDevice(arguments: ["/Markneat Dev.app/Contents/MacOS/Markneat", "-SyncDevice", "2"]))
        #expect(device.number == 2)
        #expect(device.deviceNameSuffix == " (2)")
        #expect(SyncDevice(arguments: ["/Markneat Dev.app/Contents/MacOS/Markneat"]) == nil)
    }

    /// `run.sh` passes the argument the app reads and takes the numbers it does: otherwise `--device 2` would open a copy
    /// over the dev build's own storage, or one `run.sh` can't tell apart from it.
    @Test
    func theScriptAgreesWithTheApp() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let script = try String(contentsOf: repo.appendingPathComponent("scripts/desktop/run.sh"), encoding: .utf8)
        let mentions = script.split(separator: "\n").filter { $0.localizedCaseInsensitiveContains("syncdevice") }
        #expect(mentions.count >= 3)
        #expect(mentions.allSatisfy { $0.contains(SyncDevice.flag) })
        #expect(script.contains("--args \(SyncDevice.flag) \"$device\""))
        // Its own copy, as launched, and no other device's.
        #expect(script.contains("*\" \(SyncDevice.flag) $device\")"))

        let check = try #require(script.split(separator: "\n").first { $0.contains("[[ $2 =~") })
        let pattern = try #require(check.range(of: "=~ ").map { check[$0.upperBound...] }?.split(separator: " ").first)
        let expression = try NSRegularExpression(pattern: String(pattern))
        for text in (0...10_001).map(String.init) + ["02", "+2", " 2", "2a", ""] {
            let range = NSRange(text.startIndex..., in: text)
            #expect((expression.firstMatch(in: text, range: range) != nil) == (SyncDevice.number(text) != nil), "\(text)")
        }
    }
}
#endif
