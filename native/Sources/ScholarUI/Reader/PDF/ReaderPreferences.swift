import Foundation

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

    private static let layoutKey = "reader.layout", cropKey = "reader.crop"

    var layout: PageLayout {
        get { defaults?.string(forKey: Self.layoutKey).flatMap(PageLayout.init) ?? usualLayout }
        nonmutating set { defaults?.set(newValue.rawValue, forKey: Self.layoutKey) }
    }

    /// Percent. A damaged value counts as 0.
    var crop: Double {
        get { Self.validCrop(defaults?.object(forKey: Self.cropKey)) }
        nonmutating set { defaults?.set(newValue, forKey: Self.cropKey) }
    }

    static func validCrop(_ value: Any?) -> Double {
        guard let crop = value as? Double, (0...15).contains(crop) else { return 0 }
        return crop.rounded()
    }
}
