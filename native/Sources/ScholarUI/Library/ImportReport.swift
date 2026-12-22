import Foundation
import ScholarCore

struct ImportReport: Equatable {
    struct Duplicate: Equatable { var url: URL; var projectID: String? }
    struct Failure: Equatable { var name: String; var reason: String }

    var addedIDs: [String] = []
    var duplicates: [Duplicate] = []
    var unsupported: [String] = []
    var failures: [Failure] = []
    var wasCancelled = false

    var skippedCount: Int { duplicates.count + unsupported.count + failures.count }
    var needsAttention: Bool { skippedCount > 0 }

    var title: String {
        if addedIDs.isEmpty { return skippedCount == 1 ? "The file was not added" : "No files were added" }
        return "Added \(addedIDs.count) of \(addedIDs.count + skippedCount) files"
    }

    var message: String {
        var parts: [String] = []
        if !duplicates.isEmpty {
            parts.append("Already in your library: \(Self.list(duplicates.map(\.url.lastPathComponent))).")
        }
        if !unsupported.isEmpty {
            parts.append("Not a supported format: \(Self.list(unsupported)). ScholarLens opens \(DocumentKind.importableDescription) files.")
        }
        // Group by reason: one full disk should not print fifty times.
        var reasons: [String] = []
        for failure in failures where !reasons.contains(failure.reason) { reasons.append(failure.reason) }
        for reason in reasons.prefix(3) {
            let names = failures.filter { $0.reason == reason }.map(\.name)
            parts.append("Could not be added: \(Self.list(names)). \(reason)")
        }
        if reasons.count > 3 { parts.append("Other files failed for \(reasons.count - 3) more reasons.") }
        return parts.joined(separator: "\n\n")
    }

    func merging(_ other: ImportReport) -> ImportReport {
        ImportReport(
            addedIDs: addedIDs + other.addedIDs, duplicates: duplicates + other.duplicates,
            unsupported: unsupported + other.unsupported, failures: failures + other.failures
        )
    }

    static func list(_ names: [String], limit: Int = 5) -> String {
        guard names.count > limit else { return names.joined(separator: ", ") }
        return names.prefix(limit).joined(separator: ", ") + " and \(names.count - limit) more"
    }
}

/// Turns what someone types or pastes into a web address.
enum LinkParser {
    static func url(from text: String) -> URL? {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.wholeMatch(of: /10\.\d{4,9}\/\S+/) != nil {
            text = "https://doi.org/" + text
        } else if let match = text.wholeMatch(of: /(?i)arxiv:\s*(\S+)/) {
            text = "https://arxiv.org/abs/" + match.1
        } else if !text.contains("://") {
            text = "https://" + text
        }
        guard !text.contains(where: \.isWhitespace), let url = URL(string: text),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host(), host == "localhost" || host.contains(".") || host.contains(":")
        else { return nil }
        return url
    }
}

enum DocumentNaming {
    /// Adds a number the way Finder does, so two different files with one name can be told apart.
    static func unique(_ name: String, among taken: Set<String>) -> String {
        guard taken.contains(name) else { return name }
        let hasExtension = DocumentKind(filename: name) != nil
        let base = hasExtension ? (name as NSString).deletingPathExtension : name
        let suffix = hasExtension ? "." + (name as NSString).pathExtension : ""
        var number = 2
        while taken.contains("\(base) \(number)\(suffix)") { number += 1 }
        return "\(base) \(number)\(suffix)"
    }

    /// Safe as a file name in a temporary folder.
    static func fileName(for document: Document) -> String {
        var name = document.name.replacing(/[\/:\x00-\x1F]/, with: "-")
        while name.utf8.count > 200 { name.removeLast() }
        if name.hasPrefix(".") || name.isEmpty { name = "Document" + name }
        if document.kind == .web || DocumentKind(filename: name) != document.kind {
            name += "." + document.kind.fileExtension
        }
        return name
    }
}
