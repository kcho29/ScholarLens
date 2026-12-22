import Foundation

/// One piece of an imported library, to be combined with what is already there.
public enum ImportedRecord: Sendable {
    case project(Project)
    case document(Document, file: URL)
    case annotations([Annotation], documentID: String)
    case chat([ChatMessage], ChatKey)
    case tutorSession(TutorSession, documentID: String)
    case readingPositions([String: Int])
    case settings(AppSettings)
}

public enum MergeResult: Sendable, Hashable {
    case added(Int)
    case unchanged
    /// The library has a different version, which was kept.
    case conflict
    /// The project or document it belongs to is not in the library.
    case missingOwner
    case unreadableFile
}

extension LibrarySnapshot {
    /// The rules for combining an import with a library: add what is new and keep everything already there.
    /// Stores and the app both use this, so memory and disk come to the same result.
    public mutating func merge(_ record: ImportedRecord) -> MergeResult {
        switch record {
        case .project(let project):
            guard !projects.contains(where: { $0.id == project.id }) else { return .unchanged }
            projects.append(project)
            return .added(1)

        case .document(var document, _):
            guard !hasDocument(document.id) else { return .unchanged }
            if let id = document.projectID, !hasProject(id) { document.projectID = nil }
            documents.append(document)
            return .added(1)

        case .annotations(let imported, let id):
            guard hasDocument(id) else { return .missingOwner }
            let existing = annotations[id] ?? []
            let existingIDs = Set(existing.map(\.id))
            let new = imported.filter { !existingIDs.contains($0.id) }
            guard !new.isEmpty else { return .unchanged }
            annotations[id] = existing + new
            return .added(new.count)

        case .chat(let imported, let key):
            let hasOwner = switch key {
            case .project(let id): hasProject(id)
            case .document(let id): hasDocument(id)
            }
            guard hasOwner else { return .missingOwner }
            let existing = (chats[key] ?? []).map(\.id), ids = imported.map(\.id)
            if existing.starts(with: ids) { return .unchanged }
            // Replace a chat only when the import is the same conversation carried further.
            guard ids.starts(with: existing) else { return .conflict }
            chats[key] = imported
            return .added(1)

        case .tutorSession(let session, let id):
            guard hasDocument(id) else { return .missingOwner }
            guard tutorSessions[id] == nil else { return .unchanged }
            tutorSessions[id] = session
            return .added(1)

        case .readingPositions(let imported):
            let new = imported.filter { readingPositions[$0.key] == nil && hasDocument($0.key) }
            guard !new.isEmpty else { return .unchanged }
            readingPositions.merge(new) { existing, _ in existing }
            return .added(new.count)

        case .settings(let imported):
            guard imported != settings else { return .unchanged }
            guard settings == AppSettings() else { return .conflict }
            settings = imported
            return .added(1)
        }
    }

    private func hasProject(_ id: String) -> Bool { projects.contains { $0.id == id } }
    private func hasDocument(_ id: String) -> Bool { documents.contains { $0.id == id } }
}
