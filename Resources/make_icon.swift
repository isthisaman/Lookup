// Turns an SVG into a macOS .icns:   swift Resources/make_icon.swift Resources/AppIcon.svg build/AppIcon.icns
// AppKit reads SVG itself, so this needs nothing beyond the Command Line Tools. build.sh runs it only when the
// SVG (or this file) is newer than the .icns it made last time.
import AppKit

let arguments = CommandLine.arguments
guard arguments.count == 3, let svg = NSImage(contentsOf: URL(fileURLWithPath: arguments[1])) else {
    FileHandle.standardError.write(Data("usage: swift make_icon.swift <in.svg> <out.icns>\n".utf8))
    exit(1)
}

let files = FileManager.default
let iconset = files.temporaryDirectory.appendingPathComponent("AppIcon-\(getpid()).iconset")
try files.createDirectory(at: iconset, withIntermediateDirectories: true)

// Every size an .iconset holds: 16, 32, 128, 256 and 512 pt, each at 1x and 2x.
let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = points * scale
        let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        svg.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))   // vector, so sharp at every size
        NSGraphicsContext.current = nil
        let png = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
        let name = "icon_\(points)x\(points)" + (scale == 2 ? "@2x" : "") + ".png"
        try png.write(to: iconset.appendingPathComponent(name))
    }
}

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", arguments[2]]
try iconutil.run()
iconutil.waitUntilExit()
try? files.removeItem(at: iconset)
exit(iconutil.terminationStatus)
