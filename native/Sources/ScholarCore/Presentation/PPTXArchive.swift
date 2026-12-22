import Foundation
import ZIPFoundation

/// Reads parts of an Office package with a cap on how much may be decompressed.
/// Sizes declared in the archive are never trusted.
struct PPTXArchive {
    struct Limits {
        var xmlPart = 32 << 20
        var mediaPart = 128 << 20
        var total = 768 << 20
        var entries = 50_000
    }

    struct Relationship {
        var target: String
        var type: String
    }

    private let archive: Archive
    private let entries: [String: Entry]
    private let limits: Limits
    private var remaining: Int

    init(url: URL, limits: Limits) throws {
        do { archive = try Archive(url: url, accessMode: .read) } catch {
            // Encrypted decks and .ppt files are OLE containers, not zips.
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            let isOLE = try handle.read(upToCount: 4) == Data([0xD0, 0xCF, 0x11, 0xE0])
            throw isOLE ? PresentationError.passwordProtectedOrOldFormat : .notAPresentation
        }
        var entries: [String: Entry] = [:]
        for (index, entry) in archive.enumerated() {
            guard index < limits.entries else { throw PresentationError.tooLarge }
            // Part names are case-insensitive, and some tools write backslashes.
            let path = entry.path.replacingOccurrences(of: "\\", with: "/").lowercased()
            if entry.type == .file, entries[path] == nil { entries[path] = entry }
        }
        self.entries = entries
        self.limits = limits
        remaining = limits.total
    }

    var paths: some Collection<String> { entries.keys }

    mutating func xml(_ path: String) -> Data? { read(path, limit: limits.xmlPart) }
    mutating func media(_ path: String) -> Data? { read(path, limit: limits.mediaPart) }

    private mutating func read(_ path: String, limit: Int) -> Data? {
        guard let entry = entries[path.lowercased()] else { return nil }
        let limit = min(limit, remaining)
        var data = Data()
        defer { remaining -= data.count }
        do {
            _ = try archive.extract(entry, skipCRC32: true) { chunk in
                guard data.count + chunk.count <= limit else { throw PresentationError.tooLarge }
                data.append(chunk)
            }
            return data
        } catch { return nil }
    }

    /// Internal relationships of a part by id. Targets are resolved to paths in the archive.
    mutating func relationships(of part: String) -> [String: Relationship] {
        let folder = (part as NSString).deletingLastPathComponent
        let name = (part as NSString).lastPathComponent
        let path = (folder.isEmpty ? "" : folder + "/") + "_rels/\(name).rels"
        guard let data = xml(path) else { return [:] }
        let reader = RelationshipReader()
        reader.read(data)
        return reader.found.compactMapValues { found in
            Self.resolve(found.target, from: folder).map { Relationship(target: $0, type: found.type) }
        }
    }

    /// nil when the target points outside the package.
    static func resolve(_ target: String, from folder: String) -> String? {
        let raw = target.replacingOccurrences(of: "\\", with: "/")
        let target = raw.removingPercentEncoding ?? raw
        guard !target.isEmpty, !target.contains("://") else { return nil }
        var parts = target.hasPrefix("/") ? [] : folder.split(separator: "/").map(String.init)
        for part in target.split(separator: "/") where part != "." {
            if part == ".." {
                guard parts.popLast() != nil else { return nil }
            } else {
                parts.append(String(part))
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: "/")
    }
}

private final class RelationshipReader: NSObject, XMLParserDelegate {
    var found: [String: PPTXArchive.Relationship] = [:]

    func read(_ data: Data) {
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.delegate = self
        parser.parse()
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        guard name == "Relationship", attributes["TargetMode"]?.lowercased() != "external",
              let id = attributes["Id"], let target = attributes["Target"] else { return }
        found[id] = .init(target: target, type: attributes["Type"] ?? "")
    }
}
