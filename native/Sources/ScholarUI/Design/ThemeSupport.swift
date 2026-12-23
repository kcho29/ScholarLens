import AppKit
internal import Astryx
import CoreText
import SwiftUI
import Synchronization

// How the names in Theme.swift get their values. Each is worked out once and kept, so that using one in a view costs no
// more than any other colour or font.

// MARK: Colours

/// Light or dark, and whether Increase Contrast is on.
struct LookMode: Hashable {
    var isDark: Bool
    var isStrong: Bool

    init(isDark: Bool, isStrong: Bool) { self.isDark = isDark; self.isStrong = isStrong }

    init(_ appearance: NSAppearance) {
        let look = appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua])
        self.init(isDark: look == .darkAqua || look == .accessibilityHighContrastDarkAqua, isStrong: look == .accessibilityHighContrastAqua || look == .accessibilityHighContrastDarkAqua)
    }

    init(_ environment: EnvironmentValues) { self.init(isDark: environment.colorScheme == .dark, isStrong: environment.colorSchemeContrast == .increased) }
}

extension NSColor {
    typealias Token = KeyPath<ColorTokens, Color>

    /// The theme's value in one look.
    static func fixed(_ token: Token, isDark: Bool) -> NSColor {
        let color = (isDark ? Look.theme.dark : Look.theme.light).color[keyPath: token].resolve(in: EnvironmentValues())
        return NSColor(srgbRed: CGFloat(color.red), green: CGFloat(color.green), blue: CGFloat(color.blue), alpha: CGFloat(color.opacity))
    }

    /// A colour that follows light, dark and Increase Contrast.
    static func role(_ name: String, light: Token, dark: Token, strongLight: Token? = nil, strongDark: Token? = nil) -> NSColor {
        let plain = (light: fixed(light, isDark: false), dark: fixed(dark, isDark: true))
        let strong = (light: fixed(strongLight ?? light, isDark: false), dark: fixed(strongDark ?? dark, isDark: true))
        return NSColor(name: name) { appearance in
            let mode = LookMode(appearance), colors = mode.isStrong ? strong : plain
            return mode.isDark ? colors.dark : colors.light
        }
    }

    /// The theme's main text colour, thinned until it looks like `token` on a panel. A solid grey is right on one surface;
    /// this one also reads on what the Mac draws itself, such as the grey of a selected row in a window at the back.
    static func thinned(_ name: String, like token: Token, strong: Token) -> NSColor {
        let light = fixedThinned(token, isDark: false), dark = fixedThinned(token, isDark: true)
        let strongLight = fixedThinned(strong, isDark: false), strongDark = fixedThinned(strong, isDark: true)
        return NSColor(name: name) { appearance in
            let mode = LookMode(appearance)
            return mode.isDark ? (mode.isStrong ? strongDark : dark) : (mode.isStrong ? strongLight : light)
        }
    }

    fileprivate static func fixedThinned(_ token: Token, isDark: Bool) -> NSColor {
        let ink = fixed(\.textPrimary, isDark: isDark), wanted = fixed(token, isDark: isDark), ground = fixed(isDark ? \.backgroundCard : \.backgroundBody, isDark: isDark)
        let share = (wanted.greenComponent - ground.greenComponent) / (ink.greenComponent - ground.greenComponent)
        return ink.withAlphaComponent(share.isFinite ? min(max(share, 0), 1) : 1)
    }

    /// One of the theme's colours with some of another in it.
    static func blend(_ name: String, _ token: Token, _ fraction: CGFloat, of other: Token) -> NSColor {
        let light = fixed(token, isDark: false).mixed(fraction, of: fixed(other, isDark: false)), dark = fixed(token, isDark: true).mixed(fraction, of: fixed(other, isDark: true))
        return NSColor(name: name) { LookMode($0).isDark ? dark : light }
    }

    /// Made from the Mac's accent colour, which can change while the app runs.
    static func accent(_ name: String, _ make: @escaping @Sendable (_ accent: NSColor, _ isDark: Bool) -> NSColor) -> NSColor {
        // The last answer for light and for dark. Working it out takes a few steps, and this is asked at every drawing.
        let kept = Mutex<[Bool: (accent: NSColor, color: NSColor)]>([:])
        return NSColor(name: name) { appearance in
            let isDark = LookMode(appearance).isDark
            var accent = NSColor.controlAccentColor
            appearance.performAsCurrentDrawingAppearance { accent = NSColor.controlAccentColor.usingColorSpace(.sRGB) ?? .fixed(\.accent, isDark: isDark) }
            return kept.withLock {
                if let last = $0[isDark], last.accent == accent { return last.color }
                let color = make(accent, isDark)
                $0[isDark] = (accent, color)
                return color
            }
        }
    }

    func mixed(_ fraction: CGFloat, of other: NSColor) -> NSColor {
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * fraction }
        return NSColor(srgbRed: mix(redComponent, other.redComponent), green: mix(greenComponent, other.greenComponent), blue: mix(blueComponent, other.blueComponent), alpha: 1)
    }

    /// This colour, or the nearest one to it on the way to `end` whose contrast with `ground` is at least 4.5 to 1.
    private func moved(towards end: NSColor, on ground: NSColor) -> NSColor {
        var color = self
        for step in 1...20 where color.contrast(with: ground) < 4.5 { color = mixed(CGFloat(step) / 20, of: end) }
        return color
    }

    /// Reads as text on every surface.
    func readable(isDark: Bool) -> NSColor {
        moved(towards: .fixed(\.textPrimary, isDark: isDark), on: isDark ? Self.worstSurfaces.dark : Self.worstSurfaces.light)
    }

    /// White text reads on it.
    var underWhiteText: NSColor { moved(towards: NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1), on: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)) }

    /// As WCAG measures it, from 1 to 21. Both need to be opaque and in sRGB.
    func contrast(with other: NSColor) -> CGFloat {
        func luminance(_ color: NSColor) -> CGFloat {
            func linear(_ value: CGFloat) -> CGFloat { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(color.redComponent) + 0.7152 * linear(color.greenComponent) + 0.0722 * linear(color.blueComponent)
        }
        let a = luminance(self), b = luminance(other)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
}

/// Text in one of the theme's colours that turns white on a selected row. A plain colour cannot know about the row.
private struct RowText: Sendable {
    let light, dark, strongLight, strongDark: Color.Resolved

    /// From the values for light and for dark, plain and with Increase Contrast.
    init(_ plain: (_ isDark: Bool) -> NSColor, strong: (_ isDark: Bool) -> NSColor) {
        func value(_ color: NSColor) -> Color.Resolved {
            Color.Resolved(colorSpace: .sRGB, red: Float(color.redComponent), green: Float(color.greenComponent), blue: Float(color.blueComponent), opacity: Float(color.alphaComponent))
        }
        light = value(plain(false))
        dark = value(plain(true))
        strongLight = value(strong(false))
        strongDark = value(strong(true))
    }

    init(_ token: NSColor.Token) { self.init({ .fixed(token, isDark: $0) }, strong: { .fixed(token, isDark: $0) }) }

    func resolve(in environment: EnvironmentValues, selectedOpacity: Float = 1) -> Color.Resolved {
        let mode = LookMode(environment)
        if environment.backgroundProminence == .increased { return Color.Resolved(red: 1, green: 1, blue: 1, opacity: mode.isStrong ? 1 : selectedOpacity) }
        return mode.isDark ? (mode.isStrong ? strongDark : dark) : (mode.isStrong ? strongLight : light)
    }
}

/// The main text.
struct PrimaryText: ShapeStyle {
    private static let values = RowText(\.textPrimary)
    func resolve(in environment: EnvironmentValues) -> Color.Resolved { Self.values.resolve(in: environment) }
}

/// Facts beside the main text. The system's own is too pale in light mode: about 3.9 to 1, where 4.5 to 1 is what most
/// people with weak sight can read.
struct SecondaryText: ShapeStyle {
    private static let values = RowText({ .fixedThinned(\.textSecondary, isDark: $0) }, strong: { .fixedThinned(\.textGray, isDark: $0) })
    func resolve(in environment: EnvironmentValues) -> Color.Resolved { Self.values.resolve(in: environment, selectedOpacity: 0.88) }
}

/// What went wrong, in words. The system's red is meant for shapes.
struct ErrorText: ShapeStyle {
    private static let values = RowText(\.textError)
    func resolve(in environment: EnvironmentValues) -> Color.Resolved { Self.values.resolve(in: environment) }
}

extension SwiftUI.Text {
    /// `Text` takes the system's own grey for `.secondary`, whatever its surroundings set. Through a view it takes
    /// the one from `readableText()`.
    func foregroundStyle(_ style: HierarchicalShapeStyle) -> some View { Group { self }.foregroundStyle(style) }
}

extension View {
    /// Gives everything inside the theme's text colours and font. `.tertiary` stays the system's: it is for shapes, not for text. Put it on the root of every window, sheet and popover.
    func readableText() -> some View {
        foregroundStyle(PrimaryText(), SecondaryText(), .tertiary)
            // With the Mac's own font there is nothing to set, and controls keep the size that suits them.
            .transformEnvironment(\.font) { if Look.fonts == .theme { $0 = .bodyText } }
    }
}

// MARK: Shadows

extension View {
    /// Lifts something off what lies under it. Use it on the finished shape, with its background.
    func elevation(_ level: Elevation) -> some View { shadow(color: Color(nsColor: level.tint), radius: level.radius, y: level.y) }

    /// The body of something that floats: its fill, edge and shadow.
    func raisedSurface(_ level: Elevation = .medium, radius: CGFloat = Radius.container) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(Color.raised, in: shape).overlay { shape.strokeBorder(Color.border) }.elevation(level)
    }
}

extension NSShadow {
    /// The same for AppKit, in a view whose y axis points up.
    convenience init(_ level: Elevation) {
        self.init()
        shadowColor = level.tint
        shadowBlurRadius = level.radius
        shadowOffset = NSSize(width: 0, height: -level.y)
    }
}

// MARK: Motion

extension View {
    /// Animates this view when the value changes. Changes at once with Reduce Motion.
    func motion(_ motion: Motion, value: some Equatable) -> some View { modifier(MotionModifier(motion: motion, value: value)) }
}

private struct MotionModifier<Value: Equatable>: ViewModifier {
    let motion: Motion
    let value: Value
    @Environment(\.accessibilityReduceMotion) private var isReduced

    func body(content: Content) -> some View { content.animation(isReduced ? nil : motion.animation, value: value) }
}

/// `withAnimation` in one of the app's motions. Changes at once with Reduce Motion.
@MainActor func withMotion<Result>(_ motion: Motion, _ change: () throws -> Result) rethrows -> Result {
    try withAnimation(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : motion.animation, change)
}

// MARK: Fonts

enum FontBook {
    enum Family { case heading, body }

    /// The Mac's body text is 13 points.
    static func macSize(_ size: CGFloat) -> CGFloat { (size * 13 / Look.sizes.font.body.size).rounded() }

    /// A folder of the theme's fonts, for pictures that compare them: `SCHOLARLENS_THEME_FONTS=…/themes/stone/fonts`.
    /// The files are WOFF2, which macOS reads. Never in a release.
    static let testFolder: URL? = {
        #if DEBUG
        guard let path = ProcessInfo.processInfo.environment["SCHOLARLENS_THEME_FONTS"], !path.isEmpty else { return nil }
        let folder = URL(filePath: path, directoryHint: .isDirectory)
        // The files for other scripts use the same font names, and the last one registered would win.
        for name in (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [] where name.contains(/-latin-\d+-normal/) {
            CTFontManagerRegisterFontsForURL(folder.appending(path: name) as CFURL, .process, nil)
        }
        return folder
        #else
        return nil
        #endif
    }()

    static func font(_ style: TypeStyleTokens, _ family: Family) -> Font {
        let size = macSize(style.size), textStyle = textStyle(near: size)
        if Look.fonts == .theme, let name = installed(family) {
            let face = nsFont(name, size, weight(style.weight))
            return .custom(face.fontName, size: size, relativeTo: textStyle)
        }
        // A text style rather than a size, so that it follows accessibility settings.
        return .system(textStyle).weight(Font.Weight(weight(style.weight)))
    }

    static func nsFont(_ family: Family, _ size: CGFloat, _ weight: NSFont.Weight) -> NSFont {
        guard Look.fonts == .theme, let name = installed(family) else { return .systemFont(ofSize: size, weight: weight) }
        return nsFont(name, size, weight)
    }

    private static func nsFont(_ family: String, _ size: CGFloat, _ weight: NSFont.Weight) -> NSFont {
        let face = NSFontDescriptor(fontAttributes: [.family: family, .traits: [NSFontDescriptor.TraitKey.weight: weight.rawValue]])
        return NSFont(descriptor: face, size: size) ?? .systemFont(ofSize: size, weight: weight)
    }

    private static let headingFamily = firstInstalled(Look.sizes.font.family.heading)
    private static let bodyFamily = firstInstalled(Look.sizes.font.family.body)
    private static func installed(_ family: Family) -> String? { family == .heading ? headingFamily : bodyFamily }

    /// The first of the theme's families, if this Mac has it. The rest of the list is for the web. A web font can carry the
    /// name of the lightest face, "Figtree Light", for the whole family.
    private static func firstInstalled(_ families: [String]) -> String? {
        _ = testFolder
        guard let wanted = families.first else { return nil }
        let names = CTFontManagerCopyAvailableFontFamilyNames() as? [String] ?? []
        return names.first { $0 == wanted } ?? names.first { $0.hasPrefix(wanted + " ") }
    }

    private static func weight(_ value: CGFloat) -> NSFont.Weight {
        switch value {
        case ..<450: .regular
        case ..<550: .medium
        case ..<650: .semibold
        default: .bold
        }
    }

    /// The Mac's text style of that size.
    private static func textStyle(near size: CGFloat) -> Font.TextStyle {
        let sizes: [(CGFloat, Font.TextStyle)] = [(13, .body), (12, .callout), (11, .subheadline), (10, .caption), (15, .title3), (17, .title2), (22, .title), (26, .largeTitle)]
        return sizes.min { abs($0.0 - size) < abs($1.0 - size) }!.1
    }
}

extension Font.Weight {
    fileprivate init(_ weight: NSFont.Weight) {
        switch weight {
        case .bold: self = .bold
        case .semibold: self = .semibold
        case .medium: self = .medium
        default: self = .regular
        }
    }
}
