import CoreGraphics
import Foundation
import IOKit.ps

/// What the Mac was doing during a run that slows frames whatever the code does: running on battery, in Low Power Mode,
/// or with the display asleep, when AppKit draws at a crawl. Each report carries them, and a run under any of them
/// warns, so its gate misses aren't read as the code's.
struct RunConditions: Codable {
    var onBattery = false
    var lowPowerMode = false
    var displayAsleep = false

    static func now() -> RunConditions {
        RunConditions(
            onBattery: isOnBattery(),
            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            displayAsleep: CGDisplayIsAsleep(CGMainDisplayID()) != 0
        )
    }

    /// Either's conditions: a run checks at its start and its end, so a display that slept partway counts.
    func merged(with other: RunConditions) -> RunConditions {
        RunConditions(
            onBattery: onBattery || other.onBattery,
            lowPowerMode: lowPowerMode || other.lowPowerMode,
            displayAsleep: displayAsleep || other.displayAsleep
        )
    }

    var warnings: [String] {
        var warnings: [String] = []
        if onBattery {
            warnings.append("ran on battery power")
        }
        if lowPowerMode {
            warnings.append("ran in Low Power Mode")
        }
        if displayAsleep {
            warnings.append("ran with the display asleep")
        }
        return warnings
    }

    /// One line per condition on standard error, before the verdict it casts doubt on.
    func print() {
        for warning in warnings {
            FileHandle.standardError.write(Data("warning: \(warning); frames run slower than the code alone makes them\n".utf8))
        }
    }

    private static func isOnBattery() -> Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let source = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else {
            return false
        }
        return source as String == kIOPSBatteryPowerValue
    }
}
