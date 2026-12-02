// SPDX-License-Identifier: GPL-3.0-or-later
// Rasterize the SVG with macOS's native SVG support, using an sRGB canvas.
import AppKit

guard CommandLine.arguments.count == 2 || CommandLine.arguments.count == 4 else {
    fatalError("Usage: render.swift ICON_DIRECTORY [SOURCE_STEM RESOURCE_PREFIX]")
}
let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let stem = CommandLine.arguments.count == 4 ? CommandLine.arguments[2] : "Leaf"
let prefix = CommandLine.arguments.count == 4 ? CommandLine.arguments[3] : "PCLeaf"
guard let image = NSImage(contentsOf: directory.appendingPathComponent("\(stem).svg")) else {
    fatalError("Cannot load \(stem).svg")
}
let files: [(String, Int)] = [
    ("\(stem)-preview.png", 1024),
    ("\(stem).iconset/icon_16x16.png", 16),
    ("\(stem).iconset/icon_16x16@2x.png", 32),
    ("\(stem).iconset/icon_32x32.png", 32),
    ("\(stem).iconset/icon_32x32@2x.png", 64),
    ("\(stem).iconset/icon_128x128.png", 128),
    ("\(stem).iconset/icon_128x128@2x.png", 256),
    ("\(stem).iconset/icon_256x256.png", 256),
    ("\(stem).iconset/icon_256x256@2x.png", 512),
    ("\(stem).iconset/icon_512x512.png", 512),
    ("\(stem).iconset/icon_512x512@2x.png", 1024),
    ("\(prefix)60x60@2x.png", 120),
    ("\(prefix)60x60@3x.png", 180),
    ("\(prefix)76x76.png", 76),
    ("\(prefix)76x76@2x.png", 152),
    ("\(prefix)83.5x83.5@2x.png", 167)
]
let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
for (name, pixels) in files {
    guard let context = CGContext(data: nil, width: pixels, height: pixels,
                                  bitsPerComponent: 8, bytesPerRow: 0,
                                  space: colorSpace,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        fatalError("Cannot create sRGB canvas")
    }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    image.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels),
               from: .zero, operation: .sourceOver, fraction: 1,
               respectFlipped: false, hints: [.interpolation: NSImageInterpolation.high])
    NSGraphicsContext.restoreGraphicsState()
    guard let rendered = context.makeImage(),
          let png = NSBitmapImageRep(cgImage: rendered).representation(using: .png, properties: [:]) else {
        fatalError("Cannot encode \(name)")
    }
    try png.write(to: directory.appendingPathComponent(name), options: .atomic)
}
print("Rendered SVG preview, ten macOS icon sizes and five Catalyst fallback PNGs.")
