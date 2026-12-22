import Foundation

/// What the reader remembers between launches. Without `defaults` nothing is written, which tests rely on.
@MainActor
struct ReaderPreferences {
    var defaults: UserDefaults?

    /// Tests set this to `none` before showing the whole reader.
    static var standard = ReaderPreferences(defaults: .standard)
    static let none = ReaderPreferences(defaults: nil)

    private static let layoutKey = "reader.layout", cropKey = "reader.crop"

    /// Two pages side by side unless changed, as in the web app.
    var layout: PageLayout {
        get { defaults?.string(forKey: Self.layoutKey).flatMap(PageLayout.init) ?? .paired }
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
