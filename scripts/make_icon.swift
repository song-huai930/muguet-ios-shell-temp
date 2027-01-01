import AppKit
import Foundation

let b64 = try String(contentsOfFile: "icon.b64", encoding: .utf8)
    .components(separatedBy: .whitespacesAndNewlines)
    .joined()
guard let data = Data(base64Encoded: b64, options: .ignoreUnknownCharacters),
      let srcImage = NSImage(data: data) else {
    fputs("Failed to decode icon.b64\n", stderr)
    exit(1)
}

let size = 1024
guard let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: size,
    pixelsHigh: size,
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
) else {
    exit(1)
}

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
NSGraphicsContext.current?.imageInterpolation = .high
NSColor(calibratedRed: 0.97, green: 0.95, blue: 0.94, alpha: 1.0).setFill()
NSRect(x: 0, y: 0, width: size, height: size).fill()
srcImage.draw(
    in: NSRect(x: 0, y: 0, width: size, height: size),
    from: .zero,
    operation: .sourceOver,
    fraction: 1.0
)
NSGraphicsContext.restoreGraphicsState()

guard let png = rep.representation(using: .png, properties: [:]) else { exit(1) }
let dir = "Muguet/Assets.xcassets/AppIcon.appiconset"
try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
try png.write(to: URL(fileURLWithPath: "\(dir)/icon-1024.png"))
print("Generated clean 1024x1024 AppIcon (\(png.count) bytes)")
