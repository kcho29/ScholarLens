import AppKit
internal import Astryx
import SwiftUI

// The app's look. Every colour, size, corner, shadow and font that a screen uses has a name here, and this file decides
// what the name stands for. DESIGN.md says when to use which. How the names work is in ThemeSupport.swift.

enum Look {
    /// Any theme in Vendor/Astryx: `.stone`, `.neutral`, `.matcha`, …
    static let theme = Theme.stone
    /// Sizes and fonts are the same in light and dark.
    static var sizes: Tokens { theme.light }

    enum Fonts {
        /// The Mac's own font.
        case system
        /// The theme's families, for headings and for text. The app ships Stone's, in Resources/Fonts.
        case theme
    }

    static let fonts = Fonts.theme
}

// MARK: Colours

extension NSColor {
    // Surfaces, from the back to the front. The page is the brightest thing in the window, so what it lies on is darker.
    // Stone's own steps are close together in dark, which is why light and dark take different ones.

    /// The window itself. Floating Astryx panels sit above it in both appearances.
    static let frame = role("frame", light: \.backgroundMuted, dark: \.backgroundBody)
    /// Dark-mode PDF and off-thread slide rendering: Stone's dark & light paper and ink.
    static let darkPDFPaper = fixed(\.backgroundSurface, isDark: true)
    static let darkPDFInk = fixed(\.textPrimary, isDark: true)
    static let lightPDFPaper = fixed(\.backgroundSurface, isDark: false)
    static let lightPDFInk = fixed(\.textPrimary, isDark: false)
    static let darkSlideMuted = fixed(\.textSecondary, isDark: true)
    static let lightSlideMuted = fixed(\.textSecondary, isDark: false)
    /// What pages and slides lie on.
    static let desk = role("desk", light: \.backgroundMuted, dark: \.backgroundBody)
    /// The list of documents, and Settings.
    static let sheet = role("sheet", light: \.backgroundSurface, dark: \.backgroundSurface)
    static let sidebar = role("sidebar", light: \.backgroundBody, dark: \.backgroundCard)
    /// The side panel, bars and dialogs.
    static let panel = role("panel", light: \.backgroundBody, dark: \.backgroundCard)
    /// What floats over the rest or stands out from a panel: popovers, cards, floating buttons.
    static let raised = role("raised", light: \.backgroundPopover, dark: \.backgroundPopover)
    /// The chosen tab, which has to be brighter than the track it lies in.
    static let chosenTab = role("chosenTab", light: \.backgroundSurface, dark: \.backgroundGray)
    /// Where you type.
    static let field = role("field", light: \.backgroundSurface, dark: \.backgroundSurface)

    // Fills. They are see-through, so they work on every surface.

    /// Sets something apart without a border: your own message, a code block, the track of the tabs.
    static let quietFill = role("quietFill", light: \.neutral, dark: \.neutral)
    /// Under the pointer.
    static let hoverFill = role("hoverFill", light: \.overlayHover, dark: \.overlayHover)
    static let pressedFill = role("pressedFill", light: \.overlayPressed, dark: \.overlayPressed)

    // Text and symbols.

    static let primaryText = role("primaryText", light: \.textPrimary, dark: \.textPrimary)
    /// Facts beside the main text. `.secondary` is the same inside `readableText()`, and also turns white on a selected row.
    static let secondaryText = thinned("secondaryText", like: \.textSecondary, strong: \.textGray)
    /// Symbols and marks that only decorate. Too pale for words.
    static let faintMark = role("faintMark", light: \.iconSecondary, dark: \.iconSecondary)
    /// What cannot be used now.
    static let disabledText = role("disabledText", light: \.textDisabled, dark: \.textDisabled)

    // Lines.

    /// Parts areas, and edges what floats.
    static let border = role("border", light: \.border, dark: \.border, strongLight: \.borderControl, strongDark: \.borderControl)
    /// Around controls: fields and secondary buttons.
    static let controlBorder = role("controlBorder", light: \.borderControl, dark: \.borderControl, strongLight: \.textSecondary, strongDark: \.textSecondary)

    // The one thing to do next: a primary button, or Send.

    static let actionFill = role("actionFill", light: \.accent, dark: \.accent)
    static let actionFillHover = blend("actionFillHover", \.accent, 0.12, of: \.onAccent)
    static let actionFillPressed = blend("actionFillPressed", \.accent, 0.22, of: \.onAccent)
    static let onAction = role("onAction", light: \.onAccent, dark: \.onAccent)

    // How far something has come.

    static let progressFill = role("progressFill", light: \.info, dark: \.info)
    static let progressTrack = role("progressTrack", light: \.skeleton, dark: \.skeleton)

    // What happened. Always with a symbol or words. The fill lies behind text in the colour of the same name.

    static let success = role("success", light: \.textSuccess, dark: \.textSuccess)
    static let successFill = role("successFill", light: \.backgroundGreen, dark: \.backgroundGreen)
    static let warning = role("warning", light: \.textWarning, dark: \.textWarning)
    static let warningFill = role("warningFill", light: \.backgroundYellow, dark: \.backgroundYellow)
    static let error = role("error", light: \.textError, dark: \.textError)
    static let errorFill = role("errorFill", light: \.backgroundRed, dark: \.backgroundRed)

    // The Mac's accent colour. Only for what is selected, has the keyboard, or is a link.

    /// A link, or the symbol of a tool that is on. The accent, moved towards the text colour until it reads on every surface.
    static let linkText = accent("linkText") { $0.readable(isDark: $1) }
    /// Behind white text on something selected.
    static let selectionFill = accent("selectionFill") { accent, _ in accent.underWhiteText }
    static let onSelection = NSColor.white
    /// Behind normal text on something selected.
    static let selectionTint = accent("selectionTint") { accent, _ in accent.withAlphaComponent(0.12) }
    /// Around what has the keyboard.
    static let focusRing = linkText

    /// How far the surfaces go: links must read on the worst of them.
    static let worstSurfaces = (light: fixed(\.backgroundMuted, isDark: false), dark: fixed(\.backgroundPopover, isDark: true))

    /// Black in dark. The layers of Stone's shadows keep their light tint there and would glow.
    static let shadowTint = role("shadowTint", light: \.shadow, dark: \.shadow)
    static let deepShadowTint = NSColor(name: "deepShadowTint") { LookMode($0).isDark ? .fixed(\.shadow, isDark: true) : .fixed(\.shadow, isDark: false).withAlphaComponent(0.15) }

    // Names from before the theme. New code uses the ones above.
    static let brand = linkText
    static let brandFill = selectionFill
}

extension Color {
    static let frame = Color(nsColor: .frame)
    static let desk = Color(nsColor: .desk)
    static let sheet = Color(nsColor: .sheet)
    static let sidebar = Color(nsColor: .sidebar)
    static let panel = Color(nsColor: .panel)
    static let raised = Color(nsColor: .raised)
    static let chosenTab = Color(nsColor: .chosenTab)
    static let field = Color(nsColor: .field)

    static let quietFill = Color(nsColor: .quietFill)
    static let hoverFill = Color(nsColor: .hoverFill)
    static let pressedFill = Color(nsColor: .pressedFill)

    static let primaryText = Color(nsColor: .primaryText)
    static let secondaryText = Color(nsColor: .secondaryText)
    static let faintMark = Color(nsColor: .faintMark)
    static let disabledText = Color(nsColor: .disabledText)

    static let border = Color(nsColor: .border)
    static let controlBorder = Color(nsColor: .controlBorder)

    static let actionFill = Color(nsColor: .actionFill)
    static let actionFillHover = Color(nsColor: .actionFillHover)
    static let actionFillPressed = Color(nsColor: .actionFillPressed)
    static let onAction = Color(nsColor: .onAction)

    static let progressFill = Color(nsColor: .progressFill)
    static let progressTrack = Color(nsColor: .progressTrack)

    static let success = Color(nsColor: .success)
    static let successFill = Color(nsColor: .successFill)
    static let warning = Color(nsColor: .warning)
    static let warningFill = Color(nsColor: .warningFill)
    static let error = Color(nsColor: .error)
    static let errorFill = Color(nsColor: .errorFill)

    static let linkText = Color(nsColor: .linkText)
    static let selectionFill = Color(nsColor: .selectionFill)
    static let onSelection = Color(nsColor: .onSelection)
    static let selectionTint = Color(nsColor: .selectionTint)
    static let focusRing = Color(nsColor: .focusRing)

    static let brand = linkText
    static let brandFill = selectionFill
}

// MARK: Sizes

/// Spacing steps. Prefer these to literal numbers so panels line up.
public enum Space {
    public static let xxs = Look.sizes.space.s0_5
    public static let xs = Look.sizes.space.s1
    public static let s = Look.sizes.space.s2
    public static let m = Look.sizes.space.s3
    public static let l = Look.sizes.space.s4
    public static let xl = Look.sizes.space.s6
    public static let xxl = Look.sizes.space.s8
}

enum Radius {
    /// Small things inside others: a page picture, a mark, a key.
    static let inner = Look.sizes.radius.inner
    /// Fields, tool buttons, tabs, rows, code blocks.
    static let control = Look.sizes.radius.element
    /// Popovers, dialogs, cards, messages. The theme's chat corner, 28, is for wider bubbles than a side panel has.
    static let container = Look.sizes.radius.container
}

/// Heights in Mac sizes. The theme's smallest control is the Mac's normal one.
enum ControlHeight {
    static let small: CGFloat = 22
    static let regular = Look.sizes.size.elementSm
    static let large = Look.sizes.size.elementMd
    static let bar = Look.sizes.space.s11
    static let statusBar = Look.sizes.space.s7
}

/// How far something is above what lies under it.
enum Elevation {
    /// A page on the desk, a cover, a shell panel, the chosen tab.
    case low
    /// Popovers, and buttons that float over content.
    case medium
    /// Quick open, and anything else over the whole window.
    case high

    /// The wider of the theme's two layers. One shadow costs half as much to draw as two, and looks the same at these sizes.
    private static let layers = (low: Look.sizes.shadow.low.last, medium: Look.sizes.shadow.med.last, high: Look.sizes.shadow.high.last)

    private var layer: ShadowLayer? {
        switch self {
        case .low: Self.layers.low
        case .medium: Self.layers.medium
        case .high: Self.layers.high
        }
    }

    /// Half of what CSS calls blur.
    var radius: CGFloat { (layer?.blur ?? 0) / 2 }
    var y: CGFloat { layer?.y ?? 0 }
    var tint: NSColor {
        switch self {
        case .low, .medium: .shadowTint
        case .high: .deepShadowTint
        }
    }
}

// MARK: Motion

/// Only for what appears, leaves or moves. Hover, page turns, quick open and streaming text change at once.
enum Motion {
    /// A button that appears over content.
    case quick
    /// The find bar, a list changing into its detail.
    case standard
    /// The side panel.
    case large

    /// Astryx's Swift package has no motion values yet. These are Stone's from the web: fast 125 ms and medium 300 ms, in
    /// steps of 0.75, with the standard curve. Its slower steps are left out.
    var seconds: Double {
        switch self {
        case .quick: 0.125
        case .standard: 0.167
        case .large: 0.225
        }
    }

    var animation: Animation { .timingCurve(0.24, 1, 0.4, 1, duration: seconds) }
}

// MARK: Type

/// The theme's sizes, brought to the Mac: its body text of 14 points becomes 13, and the rest shrinks with it.
extension Font {
    /// Names the place you are in. 24 points.
    static let placeTitle = FontBook.font(Look.sizes.font.heading1, .heading)
    /// Names a screen, a dialog or an empty pane. 17 points.
    static let screenTitle = FontBook.font(Look.sizes.font.large, .heading)
    /// Names a pane or a group of content. 13 points, bold.
    static let paneTitle = FontBook.font(Look.sizes.font.heading4, .heading)
    /// The name of a document. 13 points, medium.
    static let documentTitle = FontBook.font(Look.sizes.font.label, .body)
    /// On a button or a tab. The same, and 11 points on a small one.
    static let buttonText = documentTitle
    static let smallButtonText = meta.weight(.medium)
    /// Everything else. Views without a font use it already.
    static let bodyText = FontBook.font(Look.sizes.font.body, .body)
    /// Dates, counts and other facts beside the main text. 11 points.
    static let meta = FontBook.font(Look.sizes.font.supporting, .body)
    /// Words quoted from a document. A serif in every theme, so that the paper's words are not taken for the app's.
    static let passage = Font.system(.body, design: .serif)
    /// Code. A point smaller, because the Mac's fixed-width font looks larger.
    static let codeText = Font.system(size: NSFont.codeText.pointSize, design: .monospaced)
}

extension NSFont {
    // Fonts never change once made; AppKit just does not say so.
    nonisolated(unsafe) static let bodyText = Look.fonts == .system ? preferredFont(forTextStyle: .body) : text(FontBook.macSize(Look.sizes.font.body.size))
    nonisolated(unsafe) static let codeText = monospacedSystemFont(ofSize: bodyText.pointSize - 1, weight: .regular)

    /// Text in another size or weight, such as in an answer.
    static func text(_ size: CGFloat, _ weight: Weight = .regular) -> NSFont { FontBook.nsFont(.body, size, weight) }
    static func heading(_ size: CGFloat, _ weight: Weight = .semibold) -> NSFont { FontBook.nsFont(.heading, size, weight) }
}
