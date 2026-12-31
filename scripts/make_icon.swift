import AppKit
import Foundation

let b64 = try String(contentsOfFile: "icon.b64", encoding: .utf8)
    .components(separatedBy: .whitespacesAndNewlines)
    .joined()
guard let data = Data(base64Encoded: b64, options: .ignoreUnknownCharacters),
      let srcImage = NSImage(data: data),
      let srcCG = srcImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    fputs("Failed to decode icon.b64\n", stderr)
    exit(1)
}

let size = 1024
let cs = CGColorSpaceCreateDeviceRGB()
guard let ctx = CGContext(
    data: nil,
    width: size,
    height: size,
    bitsPerComponent: 8,
    bytesPerRow: size * 4,
    space: cs,
    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
) else {
    exit(1)
}
ctx.interpolationQuality = .high
ctx.setFillColor(red: 0.97, green: 0.95, blue: 0.94, alpha: 1.0)
ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
ctx.draw(srcCG, in: CGRect(x: 0, y: 0, width: size, height: size))

guard let outCG = ctx.makeImage() else { exit(1) }
let outRep = NSBitmapImageRep(cgImage: outCG)
guard let png = outRep.representation(using: .png, properties: [:]) else { exit(1) }

let dir = "Muguet/Assets.xcassets/AppIcon.appiconset"
try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
try png.write(to: URL(fileURLWithPath: "\(dir)/icon-1024.png"))
print("Generated 1024x1024 opaque AppIcon (\(png.count) bytes)")
