// Used by scripts/accent-from-icon.sh, compiled with `xcrun swiftc`, as `accent-from-icon <icon.png> <Contents.json>`.
//
// Samples the icon's crimson (the median of its opaque, saturated red pixels) and writes `AccentColor.colorset` with a
// light and a dark variant. Both keep the sampled hue and chroma (reduced only to stay inside sRGB) and move OKLCH
// lightness no further than the contrast rules need:
// - light: at least 4.5:1 against the light text background, so white labels on the accent get 4.5:1 too;
// - dark: at least 4.5:1 against the dark text background, and white labels on the accent at least 3:1.
// `Tests/MarkneatTests/AccentColorContrastTests.swift` re-checks the written values.

import CoreGraphics
import Foundation
import ImageIO

struct RGB {
    var red: Double
    var green: Double
    var blue: Double
}

struct OKLCH {
    var lightness: Double
    var chroma: Double
    var hue: Double
}

/// macOS's `textBackgroundColor` in each appearance.
let lightBackground = RGB(red: 1, green: 1, blue: 1)
let darkBackground = RGB(red: 30.0 / 255, green: 30.0 / 255, blue: 30.0 / 255)
let white = RGB(red: 1, green: 1, blue: 1)
/// Headroom above each threshold, so rounding the components to three decimals cannot drop a ratio below it.
let margin = 0.05

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(1)
}

func linear(_ channel: Double) -> Double {
    channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
}

func gammaEncoded(_ channel: Double) -> Double {
    channel <= 0.0031308 ? channel * 12.92 : 1.055 * pow(channel, 1 / 2.4) - 0.055
}

func luminance(_ color: RGB) -> Double {
    0.2126 * linear(color.red) + 0.7152 * linear(color.green) + 0.0722 * linear(color.blue)
}

func contrast(_ first: RGB, _ second: RGB) -> Double {
    let lighter = max(luminance(first), luminance(second))
    let darker = min(luminance(first), luminance(second))
    return (lighter + 0.05) / (darker + 0.05)
}

func oklch(_ color: RGB) -> OKLCH {
    let red = linear(color.red), green = linear(color.green), blue = linear(color.blue)
    let long = cbrt(0.4122214708 * red + 0.5363325363 * green + 0.0514459929 * blue)
    let medium = cbrt(0.2119034982 * red + 0.6806995451 * green + 0.1073969566 * blue)
    let short = cbrt(0.0883024619 * red + 0.2817188376 * green + 0.6299787005 * blue)
    let lightness = 0.2104542553 * long + 0.7936177850 * medium - 0.0040720468 * short
    let axisA = 1.9779984951 * long - 2.4285922050 * medium + 0.4505937099 * short
    let axisB = 0.0259040371 * long + 0.7827717662 * medium - 0.8086757660 * short
    return OKLCH(lightness: lightness, chroma: hypot(axisA, axisB), hue: atan2(axisB, axisA))
}

/// The sRGB color for `color`, or `nil` when it falls outside the sRGB gamut.
func rgb(_ color: OKLCH) -> RGB? {
    let axisA = color.chroma * cos(color.hue), axisB = color.chroma * sin(color.hue)
    let long = pow(color.lightness + 0.3963377774 * axisA + 0.2158037573 * axisB, 3)
    let medium = pow(color.lightness - 0.1055613458 * axisA - 0.0638541728 * axisB, 3)
    let short = pow(color.lightness - 0.0894841775 * axisA - 1.2914855480 * axisB, 3)
    let channels = [
        4.0767416621 * long - 3.3077115913 * medium + 0.2309699292 * short,
        -1.2684380046 * long + 2.6097574011 * medium - 0.3413193965 * short,
        -0.0041960863 * long - 0.7034186147 * medium + 1.7076147010 * short
    ]
    guard channels.allSatisfy({ $0 >= -0.0001 && $0 <= 1.0001 }) else {
        return nil
    }
    let encoded = channels.map { gammaEncoded(min(max($0, 0), 1)) }
    return RGB(red: encoded[0], green: encoded[1], blue: encoded[2])
}

/// `color` at `lightness`, giving up only as much chroma as the sRGB gamut requires.
func inGamut(_ color: OKLCH, lightness: Double) -> RGB {
    var chroma = color.chroma
    while chroma > 0 {
        if let mapped = rgb(OKLCH(lightness: lightness, chroma: chroma, hue: color.hue)) {
            return mapped
        }
        chroma -= 0.001
    }
    guard let gray = rgb(OKLCH(lightness: lightness, chroma: 0, hue: color.hue)) else {
        fail("lightness \(lightness) is outside sRGB")
    }
    return gray
}

/// The lightness closest to `start` (searching toward `direction`) at which `isAcceptable` holds.
func solveLightness(from start: Double, direction: Double, color: OKLCH, isAcceptable: (RGB) -> Bool) -> Double {
    var lightness = start
    while lightness >= 0, lightness <= 1 {
        if isAcceptable(inGamut(color, lightness: lightness)) {
            return lightness
        }
        lightness += direction * 0.001
    }
    fail("no lightness satisfies the contrast rules")
}

func samplePixels(at path: String) -> [RGB] {
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
          let space = CGColorSpace(name: CGColorSpace.sRGB) else {
        fail("couldn't read \(path)")
    }
    let width = image.width, height = image.height
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
        guard let context = CGContext(
            data: buffer.baseAddress,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return false
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return true
    }
    guard drawn else {
        fail("couldn't draw \(path)")
    }
    var pixels: [RGB] = []
    // The artwork is drawn just short of opaque (alpha 250–254, mostly 253), so "opaque" allows a little translucency; channels come
    // back premultiplied, so divide by alpha to recover the artwork's own color.
    for offset in stride(from: 0, to: bytes.count, by: 4) where bytes[offset + 3] >= 250 {
        let alpha = Double(bytes[offset + 3])
        let color = RGB(red: Double(bytes[offset]) / alpha, green: Double(bytes[offset + 1]) / alpha, blue: Double(bytes[offset + 2]) / alpha)
        let high = max(color.red, color.green, color.blue), low = min(color.red, color.green, color.blue)
        // Saturated and red-dominant: the crimson artwork itself, not anti-aliased edges, highlights, or pale marks.
        if high > 0.25, (high - low) / high > 0.6, color.red == high, color.green < color.red * 0.5 {
            pixels.append(color)
        }
    }
    guard !pixels.isEmpty else {
        fail("no crimson pixels in \(path)")
    }
    return pixels
}

func median(_ values: [Double]) -> Double {
    let sorted = values.sorted()
    return sorted[sorted.count / 2]
}

func hex(_ color: RGB) -> String {
    String(format: "#%02X%02X%02X", Int((color.red * 255).rounded()), Int((color.green * 255).rounded()), Int((color.blue * 255).rounded()))
}

func rounded(_ color: RGB) -> RGB {
    RGB(red: (color.red * 1000).rounded() / 1000, green: (color.green * 1000).rounded() / 1000, blue: (color.blue * 1000).rounded() / 1000)
}

func components(_ color: RGB) -> [String: String] {
    [
        "alpha": "1.000",
        "red": String(format: "%.3f", color.red),
        "green": String(format: "%.3f", color.green),
        "blue": String(format: "%.3f", color.blue)
    ]
}

guard CommandLine.arguments.count == 3 else {
    fail("usage: accent-from-icon <icon.png> <AccentColor.colorset/Contents.json>")
}

let samples = samplePixels(at: CommandLine.arguments[1]).map(oklch)
let sampled = OKLCH(
    lightness: median(samples.map(\.lightness)),
    chroma: median(samples.map(\.chroma)),
    hue: atan2(samples.map { sin($0.hue) }.reduce(0, +), samples.map { cos($0.hue) }.reduce(0, +))
)
let sampledColor = inGamut(sampled, lightness: sampled.lightness)

// Light: darken only if the sampled crimson is too light for 4.5:1 on the light background.
let lightLightness = solveLightness(from: sampled.lightness, direction: -1, color: sampled) {
    contrast(rounded($0), lightBackground) >= 4.5 + margin
}
// Dark: lighten from the sampled crimson until it reads on the dark background, then confirm white labels still do.
let darkLightness = solveLightness(from: sampled.lightness, direction: 1, color: sampled) {
    contrast(rounded($0), darkBackground) >= 4.5 + margin
}
let light = rounded(inGamut(sampled, lightness: lightLightness))
let dark = rounded(inGamut(sampled, lightness: darkLightness))
guard contrast(white, dark) >= 3 else {
    fail("white on the dark accent \(hex(dark)) is only \(String(format: "%.2f", contrast(white, dark))):1")
}

let colorset: [String: Any] = [
    "colors": [
        ["color": ["color-space": "srgb", "components": components(light)], "idiom": "universal"],
        [
            "appearances": [["appearance": "luminosity", "value": "dark"]],
            "color": ["color-space": "srgb", "components": components(dark)],
            "idiom": "universal"
        ]
    ],
    "info": ["author": "xcode", "version": 1]
]
do {
    let data = try JSONSerialization.data(withJSONObject: colorset, options: [.prettyPrinted, .sortedKeys])
    try (data + Data("\n".utf8)).write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
} catch {
    fail("couldn't write \(CommandLine.arguments[2]): \(error)")
}

print("sampled \(hex(sampledColor)) from \(samples.count) pixels")
print(String(format: "light %@: %.2f:1 on the light background", hex(light), contrast(light, lightBackground)))
print(String(
    format: "dark  %@: %.2f:1 on the dark background, white label %.2f:1",
    hex(dark), contrast(dark, darkBackground), contrast(white, dark)
))
