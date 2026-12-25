#!/usr/bin/env swift
// Makes every size of the app icon from app-icon.jpg at the top of the repository.
// Run it from anywhere after changing that picture: swift app/make-icon.swift
import AppKit

let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let icons = app.appending(path: "App/Assets.xcassets/AppIcon.appiconset")
let picture = app.deletingLastPathComponent().appending(path: "app-icon.jpg")
guard let source = CGImageSourceCreateWithURL(picture as CFURL, nil), let whole = CGImageSourceCreateImageAtIndex(source, 0, nil),
      whole.width == whole.height else { fatalError("app-icon.jpg is missing or not square") }

// The edge of the board, which would look ragged inside the icon's own rounded corners
let edge = Double(whole.width) * 0.043
let wood = whole.cropping(to: CGRect(x: 0, y: 0, width: whole.width, height: whole.height).insetBy(dx: edge, dy: edge).integral)!

func write(_ name: String, _ side: Int, opaque: Bool, draw: (CGContext, Double) -> Void) {
    let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: (opaque ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast).rawValue)!
    context.interpolationQuality = .high
    draw(context, Double(side))
    let file = CGImageDestinationCreateWithURL(icons.appending(path: name) as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(file, context.makeImage()!, nil)
    guard CGImageDestinationFinalize(file) else { fatalError("Could not write \(name)") }
}

// iOS rounds the corners itself, and does not take transparency.
write("ios.png", 1024, opaque: true) { context, side in
    context.draw(wood, in: CGRect(x: 0, y: 0, width: side, height: side))
}

// On the Mac the rounded shape, its margin and its shadow are part of the picture.
for side in [16, 32, 64, 128, 256, 512, 1024] {
    write("mac\(side).png", side, opaque: false) { context, side in
        let unit = side / 1024
        let tile = CGRect(x: 100 * unit, y: 100 * unit, width: 824 * unit, height: 824 * unit)
        let shape = CGPath(roundedRect: tile, cornerWidth: 185 * unit, cornerHeight: 185 * unit, transform: nil)
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -10 * unit), blur: 20 * unit, color: CGColor(gray: 0, alpha: 0.35))
        context.addPath(shape)
        context.setFillColor(CGColor(gray: 0.5, alpha: 1))
        context.fillPath()
        context.restoreGState()
        context.addPath(shape)
        context.clip()
        context.draw(wood, in: tile)
    }
}
