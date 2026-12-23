import AppKit
import ScholarCore
import SwiftUI
import Testing
@testable import ScholarUI

/// Measures the contrast of text as drawn, on every screen, in light and dark.
@MainActor @Suite(.serialized) struct ContrastTests {
    @Test(arguments: Screens.names, [false, true]) func textCanBeRead(name: String, dark: Bool) async throws {
        AccessibleNode.turnOn()
        let screen = try await Screens.make(name)
        defer { screen.close() }
        let hosted = Hosted(screen.view.readableText().background(Color(nsColor: .windowBackgroundColor)), width: screen.width, height: screen.height, dark: dark)
        await hosted.settle(12)
        let picture = try #require(Picture(of: hosted.host))
        if let folder = ProcessInfo.processInfo.environment["SCHOLAR_SNAPSHOTS"] {
            try picture.bitmap.representation(using: .png, properties: [:])?.write(to: URL(filePath: folder).appending(path: "\(name)-\(dark ? "dark" : "light").png"))
        }
        var measured = 0
        for node in AccessibleNode(hosted.host).all where node.isEnabled && node.subrole != "AXSwitch" && ["AXStaticText", "AXButton", "AXHeading", "AXLink", "AXCheckBox", "AXMenuButton", "AXRadioButton"].contains(node.role) {
            let frame = hosted.host.convert(hosted.window.convertFromScreen(node.frame), from: nil)
            // Nothing is drawn there: scrolled away, or shown only under the pointer.
            guard let contrast = picture.contrast(in: frame), contrast > 1.05 else { continue }
            // A selected sidebar row is a material that an offscreen picture leaves black. No surface is black in light.
            if !dark, picture.background(in: frame) == 0 { continue }
            measured += 1
// The send button is a symbol in the accent colour, and a highlight colour is a dot. Symbols need 3 to 1.
            #expect(contrast >= (node.label == "Send" || node.label.hasPrefix("Highlight in") ? 3 : 4.5), "\(node.role) “\(node.label.isEmpty ? node.value : node.label)”")
        }
        // The article's text is drawn by its web view, but its controls are not.
        #expect(measured > 0)
    }

    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
    func greyAndRedTextCanBeRead(appearance: NSAppearance.Name) throws {
        let look = try #require(NSAppearance(named: appearance))
        func measure(_ text: some View) throws -> Double {
            let host = NSHostingView(rootView: text.font(.title.bold()).frame(width: 200, height: 60).background(Color(nsColor: .textBackgroundColor)).readableText())
            host.frame.size = host.fittingSize
            let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            window.appearance = look
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            return try #require(Picture(of: host)?.contrast(in: host.bounds))
        }
        let plain = try measure(Text("Hello").foregroundStyle(.secondary)), fixed = try measure(Text("Hello").foregroundStyle(Color.secondaryText)), error = try measure(InlineError(message: "Hello"))
        #expect(min(plain, fixed) >= 4.5)
        #expect(error >= 4.5)
    }

    /// Resolved rather than drawn: AppKit has these appearances only while the setting is on.
    @Test(arguments: [ColorScheme.light, .dark]) func increaseContrastAndSelectedRowsStrengthenGrey(scheme: ColorScheme) {
        var environment = EnvironmentValues()
        environment.colorScheme = scheme
        let plain = SecondaryText().resolve(in: environment).opacity
        environment._colorSchemeContrast = .increased
        #expect(SecondaryText().resolve(in: environment).opacity > plain)
        environment.backgroundProminence = .increased
        #expect(SecondaryText().resolve(in: environment) == Color.Resolved(red: 1, green: 1, blue: 1))
    }
}

/// A view's pixels, for measuring.
@MainActor struct Picture {
    let bitmap: NSBitmapImageRep
    private let height: CGFloat
    private let scale: CGFloat
    private let isFlipped: Bool

    init?(of view: NSView) {
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width) * 2, pixelsHigh: Int(view.bounds.height) * 2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        bitmap.size = view.bounds.size
        view.cacheDisplay(in: view.bounds, to: bitmap)
        self.bitmap = bitmap
        height = view.bounds.height
        scale = 2
        isFlipped = view.isFlipped
    }

    /// Between the most common colour, taken for the background, and the colour furthest from it. Nil outside the view.
    func contrast(in frame: CGRect) -> Double? {
        guard let counts = colors(in: frame), let background = counts.max(by: { $0.value < $1.value })?.key else { return nil }
        let base = Self.luminance(background)
        return counts.keys.map { Self.contrast(base, Self.luminance($0)) }.max()
    }

    /// The most common colour, as 0xRRGGBB.
    func background(in frame: CGRect) -> Int? { colors(in: frame)?.max { $0.value < $1.value }?.key }

    private func colors(in frame: CGRect) -> [Int: Int]? {
        let top = isFlipped ? frame.minY : height - frame.maxY
        let area = CGRect(x: frame.minX * scale, y: top * scale, width: frame.width * scale, height: frame.height * scale).integral
        guard area.width > 4, area.height > 4, CGRect(x: 0, y: 0, width: bitmap.pixelsWide, height: bitmap.pixelsHigh).contains(area), let data = bitmap.bitmapData else { return nil }
        var counts: [Int: Int] = [:]
        for y in Int(area.minY)..<Int(area.maxY) {
            for x in Int(area.minX)..<Int(area.maxX) {
                let pixel = data + y * bitmap.bytesPerRow + x * 4
                counts[Int(pixel[0]) << 16 | Int(pixel[1]) << 8 | Int(pixel[2]), default: 0] += 1
            }
        }
        return counts
    }

    private static func contrast(_ a: Double, _ b: Double) -> Double { (max(a, b) + 0.05) / (min(a, b) + 0.05) }

    private static func luminance(_ color: Int) -> Double {
        func channel(_ value: Int) -> Double {
            let value = Double(value & 255) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(color >> 16) + 0.7152 * channel(color >> 8) + 0.0722 * channel(color)
    }
}
