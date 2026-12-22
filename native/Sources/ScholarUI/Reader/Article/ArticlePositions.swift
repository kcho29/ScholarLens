import Foundation

/// Where the reader was in each article, as an offset in its text. Kept here because a reading position in the library
/// is a page, and an article is one page. Without `defaults` nothing is written.
@MainActor
struct ArticlePositions {
    var defaults: UserDefaults?

    /// Tests replace this, so that they write no preferences.
    static var standard = ArticlePositions(defaults: .standard)
    private static let key = "reader.articlePositions"

    private var all: [String: Int] { defaults?.dictionary(forKey: Self.key) as? [String: Int] ?? [:] }

    subscript(_ documentID: String) -> Int { max(0, all[documentID] ?? 0) }

    /// Forgets documents that are no longer in the library.
    func save(_ offset: Int, for documentID: String, keeping documents: Set<String>) {
        guard let defaults else { return }
        var positions = all.filter { documents.contains($0.key) }
        positions[documentID] = offset > 0 && documents.contains(documentID) ? offset : nil
        defaults.set(positions, forKey: Self.key)
    }
}
