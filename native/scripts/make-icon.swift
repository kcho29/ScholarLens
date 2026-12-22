#!/usr/bin/env swift
// Draws the app icon, a sheet of paper with one line marked, and writes Support/AppIcon.icns.
// Usage: swift scripts/make-icon.swift [folder for PNG copies]
import AppKit
import SwiftUI

let support = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "Support")
let copies = CommandLine.arguments.dropFirst().first.map { URL(filePath: $0, directoryHint: .isDirectory) }

func color(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func rounded(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
    RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect).cgPath
}

/// All measures are on Apple's 1024-point grid, whose tile is 824 points wide.
func draw(in context: CGContext, pixels: Int) {
    let scale = CGFloat(pixels) / 1024
    // Keeps edges on whole pixels, which is what makes the small sizes sharp.
    func snap(_ value: CGFloat) -> CGFloat { (value * scale).rounded() / scale }
    func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect {
        let left = snap(x), top = snap(y)
        return CGRect(x: left, y: top, width: max(snap(x + width) - left, 1 / scale), height: max(snap(y + height) - top, 1 / scale))
    }
    context.scaleBy(x: scale, y: -scale)
    context.translateBy(x: 0, y: -1024)

    let tile = rounded(box(100, 100, 824, 824), 186)
    context.saveGState()
    if pixels >= 64 { context.setShadow(offset: CGSize(width: 0, height: -10 * scale), blur: 20 * scale, color: color(0x000000, 0.28)) }
    context.addPath(tile)
    context.setFillColor(color(0x4A6076))
    context.fillPath()
    context.restoreGState()

    // The small sizes have room for a bigger sheet and fewer lines only.
    let isSmall = pixels <= 32
    let sheet = pixels == 16 ? box(320, 256, 384, 512) : isSmall ? box(284, 220, 456, 584) : box(304, 232, 416, 560)
    context.saveGState()
    if pixels >= 64 { context.setShadow(offset: CGSize(width: 0, height: -8 * scale), blur: 26 * scale, color: color(0x000000, 0.25)) }
    context.addPath(rounded(sheet, isSmall ? 40 : 26))
    context.setFillColor(color(0xFBFAF6))
    context.fillPath()
    context.restoreGState()

    let ink = color(0x8C959E), mark = color(0xF3CB52)
    func line(_ rect: CGRect, _ fill: CGColor, radius: CGFloat) {
        context.addPath(CGPath(roundedRect: rect, cornerWidth: min(radius, rect.width / 2, rect.height / 2), cornerHeight: min(radius, rect.width / 2, rect.height / 2), transform: nil))
        context.setFillColor(fill)
        context.fillPath()
    }
    if pixels == 16 {
        line(box(384, 320, 256, 64), ink, radius: 0)
        line(box(384, 448, 256, 128), mark, radius: 0)
        line(box(384, 640, 192, 64), ink, radius: 0)
    } else if isSmall {
        line(box(348, 316, 328, 62), ink, radius: 8)
        line(box(348, 444, 328, 128), mark, radius: 8)
        line(box(348, 638, 264, 62), ink, radius: 8)
    } else {
        line(box(360, 296, 208, 30), color(0x4A6076), radius: 8)
        line(box(360, 376, 304, 18), ink, radius: 9)
        line(box(360, 424, 304, 18), ink, radius: 9)
        line(box(346, 466, 332, 82), mark, radius: 12)
        line(box(360, 480, 304, 18), color(0x5B5130), radius: 9)
        line(box(360, 518, 248, 18), color(0x5B5130), radius: 9)
        line(box(360, 574, 304, 18), ink, radius: 9)
        line(box(360, 622, 304, 18), ink, radius: 9)
        line(box(360, 670, 176, 18), ink, radius: 9)
    }
}

func png(_ pixels: Int) throws -> Data {
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { throw CocoaError(.fileWriteUnknown) }
    draw(in: context, pixels: pixels)
    guard let image = context.makeImage(), let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
    return data
}

let files = FileManager.default
let set = files.temporaryDirectory.appending(path: "ScholarLens-\(UUID().uuidString).iconset", directoryHint: .isDirectory)
try files.createDirectory(at: set, withIntermediateDirectories: true)
defer { try? files.removeItem(at: set) }
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let data = try png(points * scale), name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try data.write(to: set.appending(path: name))
        if let copies { try data.write(to: copies.appending(path: name)) }
    }
}
let pack = Process()
pack.executableURL = URL(filePath: "/usr/bin/iconutil")
pack.arguments = ["--convert", "icns", "--output", support.appending(path: "AppIcon.icns").path, set.path]
try pack.run()
pack.waitUntilExit()
if pack.terminationStatus != 0 { fatalError("iconutil could not write the icon.") }
