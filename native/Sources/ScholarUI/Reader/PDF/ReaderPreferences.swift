import Foundation

/// Whether PDF pages follow the app's Light/Dark mode, stay light, or stay in dark mode.
enum PaperAppearance: String, CaseIterable, Sendable {
    case matchApp, light, dark

    var label: String {
        switch self {
        case .matchApp: "Auto"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    func isDark(appIsDark: Bool) -> Bool {
        switch self {
        case .matchApp: appIsDark
        case .light: false
        case .dark: true
        }
    }
}

/// What the reader remembers between launches. Without `defaults` nothing is written, which tests rely on.
@MainActor
struct ReaderPreferences {
    var defaults: UserDefaults?
    /// The layout until the reader chooses one. The web app starts with two pages, but beside the side panel their
    /// text is too small to read.
    var usualLayout = PageLayout.single

    /// Tests set this to `none` before showing the whole reader.
    static var standard = ReaderPreferences(defaults: .standard)
    static let none = ReaderPreferences(defaults: nil)

    private static let layoutKey = "reader.layout", cropKey = "reader.crop", distancesKey = "reader.pageDistances", paperKey = "reader.paperAppearance"

    var layout: PageLayout {
        get { defaults?.string(forKey: Self.layoutKey).flatMap(PageLayout.init) ?? usualLayout }
        nonmutating set { defaults?.set(newValue.rawValue, forKey: Self.layoutKey) }
    }

    var paperAppearance: PaperAppearance {
        get { defaults?.string(forKey: Self.paperKey).flatMap(PaperAppearance.init) ?? .matchApp }
        nonmutating set { defaults?.set(newValue.rawValue, forKey: Self.paperKey) }
    }

    /// Percent. A damaged value counts as 0.
    var crop: Double {
        get { Self.validCrop(defaults?.object(forKey: Self.cropKey)) }
        nonmutating set { defaults?.set(newValue, forKey: Self.cropKey) }
    }

    /// Kept for each document, since their margins differ.
    func distance(for documentID: String) -> Double { PageDistance.valid(defaults?.dictionary(forKey: Self.distancesKey)?[documentID]) }

    func setDistance(_ distance: Double, for documentID: String) {
        var all = defaults?.dictionary(forKey: Self.distancesKey) ?? [:]
        all[documentID] = distance == 0 ? nil : distance
        defaults?.set(all, forKey: Self.distancesKey)
    }

    static func validCrop(_ value: Any?) -> Double {
        guard let crop = value as? Double, (0...15).contains(crop) else { return 0 }
        return crop.rounded()
    }
}
