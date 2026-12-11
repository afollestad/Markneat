import Foundation
import Testing

@testable import MarkneatKitMac
import MarkneatTestSupport

struct ProvisioningProfileTests {
    @Test
    func expiryIsReadFromTheSignedPropertyList() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let expiry = Date(timeIntervalSince1970: 1_900_000_000)
        let plist = try PropertyListSerialization.data(fromPropertyList: ["Name": "Markneat", "ExpirationDate": expiry], format: .xml, options: 0)
        let profile = folder.url.appendingPathComponent("embedded.provisionprofile")
        try (Data([0x30, 0x80, 0x06, 0x09]) + plist + Data([0xA0, 0x82, 0x00, 0x00])).write(to: profile)
        let garbage = try folder.write("no property list here", to: "garbage.provisionprofile")

        #expect(ProvisioningProfile.expirationDate(of: profile) == expiry)
        #expect(ProvisioningProfile.expirationDate(of: garbage) == nil)
        #expect(ProvisioningProfile.expirationDate(of: folder.url.appendingPathComponent("missing")) == nil)
    }
}
