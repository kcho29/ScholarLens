import AppKit
import SwiftUI
import Testing
@testable import ScholarUI

/// The values behind the names in Theme.swift. What they look like on the screens is measured in ContrastTests.
@MainActor @Suite struct ThemeTests {
    private nonisolated static let looks: [NSAppearance.Name] = [.aqua, .darkAqua]

    private func value(_ color: NSColor, _ look: NSAppearance.Name) throws -> NSColor {
        var found: NSColor?
        try #require(NSAppearance(named: look)).performAsCurrentDrawingAppearance { found = color.usingColorSpace(.sRGB) }
        return try #require(found)
    }

    private func hex(_ color: NSColor, _ look: NSAppearance.Name) throws -> String {
        hexText(try value(color, look))
    }

    private func hexText(_ color: NSColor) -> String {
        [color.redComponent, color.greenComponent, color.blueComponent].map { String(format: "%02X", Int(($0 * 255).rounded())) }.joined()
    }

    /// A few of Stone's own values, to notice a mix-up of tokens or of light and dark. A new theme changes these.
    @Test func rolesAreStones() throws {
        #expect(try Self.looks.map { try hex(.desk, $0) } == ["E2E2E8", "101018"])
        #expect(try Self.looks.map { try hex(.sheet, $0) } == ["FFFFFF", "1B1B21"])
        #expect(try Self.looks.map { try hex(.panel, $0) } == ["F0F0F7", "25252A"])
        #expect(try Self.looks.map { try hex(.raised, $0) } == ["FFFFFF", "302F36"])
        #expect(try Self.looks.map { try hex(.actionFill, $0) } == ["25252A", "F0F0F9"])
        #expect([Space.xxs, Space.xs, Space.s, Space.m, Space.l, Space.xl, Space.xxl] == [2, 4, 8, 12, 16, 24, 32])
        #expect([Radius.inner, Radius.control, Radius.container] == [4, 8, 12])
        #expect([ControlHeight.small, ControlHeight.regular, ControlHeight.large, ControlHeight.bar] == [22, 28, 32, 44])
        #expect([Elevation.low, .medium, .high].map(\.radius) == [4, 6, 12])
        #expect(NSFont.bodyText.pointSize == 13)
    }

    @Test(arguments: looks) func textReadsOnEverySurface(look: NSAppearance.Name) throws {
        for surface in [NSColor.desk, .sheet, .sidebar, .panel, .raised, .field] {
            let ground = try value(surface, look)
            for text in [NSColor.primaryText, .secondaryText, .success, .warning, .error, .linkText] {
                let ink = try value(text, look)
                #expect(ground.mixed(ink.alphaComponent, of: ink).contrast(with: ground) >= 4.5, "\(text.colorNameComponent) on \(surface.colorNameComponent)")
            }
        }
        for (text, fill) in [(NSColor.onAction, NSColor.actionFill), (.onAction, .actionFillHover), (.onAction, .actionFillPressed), (.success, .successFill), (.warning, .warningFill), (.error, .errorFill), (.onSelection, .selectionFill)] {
            #expect(try value(text, look).contrast(with: value(fill, look)) >= 4.5, "\(fill.colorNameComponent)")
        }
    }

    /// The thinned grey is the theme's own on a panel, 5F5F64 and ABABB3, but for a rounding.
    @Test func secondaryTextIsStones() throws {
        #expect(try Self.looks.map { look in
            let ink = try value(.secondaryText, look)
            return hexText(try value(.panel, look).mixed(ink.alphaComponent, of: ink))
        } == ["5F5F65", "ABABB3"])
    }

    /// People choose the accent, so all of the Mac's have to work, and one that is almost white or black.
    @Test(arguments: looks) func everyAccentCanBeRead(look: NSAppearance.Name) throws {
        let isDark = look == .darkAqua
        let white = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1), black = NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
        for accent in try [NSColor.systemBlue, .systemPurple, .systemPink, .systemRed, .systemOrange, .systemYellow, .systemGreen, .systemGray].map({ try value($0, look) }) + [white, black] {
            #expect(accent.readable(isDark: isDark).contrast(with: isDark ? NSColor.worstSurfaces.dark : NSColor.worstSurfaces.light) >= 4.5, "\(accent)")
            #expect(accent.underWhiteText.contrast(with: white) >= 4.5, "\(accent)")
        }
        // One that reads already is left as it is.
        let text = try value(.primaryText, look)
        #expect(text.readable(isDark: isDark) == text)
    }

    @Test(arguments: [ColorScheme.light, .dark]) func theMainTextTurnsWhiteOnASelectedRow(scheme: ColorScheme) {
        var environment = EnvironmentValues()
        environment.colorScheme = scheme
        environment.backgroundProminence = .increased
        #expect(PrimaryText().resolve(in: environment) == Color.Resolved(red: 1, green: 1, blue: 1))
    }
}
