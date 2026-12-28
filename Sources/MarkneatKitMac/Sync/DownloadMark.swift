import CoreServices
import Foundation

/// macOS's quarantine, which has Gatekeeper check a file before another app opens it: only what a browser, say, marks so.
public enum DownloadMark {
    public static func add(to file: URL) {
        var file = file
        var values = URLResourceValues()
        values.quarantineProperties = [kLSQuarantineTypeKey as String: kLSQuarantineTypeOtherDownload as String]
        try? file.setResourceValues(values)
    }
}
