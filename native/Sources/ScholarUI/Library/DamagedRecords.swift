import AppKit
import ScholarCore

/// Explains records the store set aside because it could not read them.
enum DamagedRecords {
    /// The store names each file after the kind of record it held.
    static func summary(_ files: [String]) -> String {
        let kinds: [(prefix: String, one: String, many: String)] = [
            ("documents-", "the details of 1 document", "the details of %d documents"),
            ("projects-", "1 project", "%d projects"),
            ("annotations-", "the notes and highlights of 1 document", "the notes and highlights of %d documents"),
            ("chats-", "1 chat", "%d chats"),
            ("tutor-", "1 tutor session", "%d tutor sessions"),
            ("settings-", "some settings", "some settings"),
            ("reading-positions-", "your reading positions", "your reading positions"),
        ]
        var parts: [String] = []
        var others = files.count
        for kind in kinds {
            let count = files.count { $0.hasPrefix(kind.prefix) }
            others -= count
            if count > 0 { parts.append(count == 1 ? kind.one : String(format: kind.many, count)) }
        }
        if others > 0 { parts.append(others == 1 ? "1 other file" : "\(others) other files") }
        return parts.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))
    }
}

extension LibraryModel {
    func revealDamagedRecords() {
        guard let store = app.services.store as? FileLibraryStore else { return }
        NSWorkspace.shared.open(store.root.appending(path: "damaged", directoryHint: .isDirectory))
    }
}
