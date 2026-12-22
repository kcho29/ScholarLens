import Foundation

public enum WebLibraryError: LocalizedError, Equatable {
    case notALibrary(String)
    case damaged(String)

    public var errorDescription: String? {
        switch self {
        case .notALibrary(let name): "“\(name)” has no ScholarLens web library. Choose the exported folder, the one that holds documents.json."
        case .damaged(let file): "“\(file)” is damaged and could not be read. Export the web library again, then retry."
        }
    }
}

/// Something in the web data that was not imported, worded for the user.
public struct SkippedItem: Sendable, Hashable {
    public var item: String
    public var reason: String
    /// A document that is listed in the web library while its file is gone.
    public var isMissingFile = false
}

/// The contents of a `.scholarlens-data` folder, converted but not yet saved.
public struct WebLibrary: Sendable {
    /// Only documents whose file is present. `settings` is meaningful only when `hasSettings` is true.
    public private(set) var contents = LibrarySnapshot()
    /// The original bytes, by document id. Left on disk because they can be large.
    public private(set) var files: [String: URL] = [:]
    public private(set) var hasSettings = false
    public private(set) var geminiKey: String?
    public private(set) var skipped: [SkippedItem] = []

    /// Accepts the data folder or the folder that contains it.
    public init(folder: URL) throws {
        let nested = folder.appending(path: ".scholarlens-data", directoryHint: .isDirectory)
        let hasNested = FileManager.default.fileExists(atPath: nested.path(percentEncoded: false))
        let root = hasNested ? nested : folder

        let documents = try Self.read("documents.json", in: root)
        var state: WebJSON?
        do {
            state = try Self.read("state.json", in: root)
        } catch WebLibraryError.damaged where documents != nil {
            skip("Projects, notes, chats and settings", "The file state.json is damaged.")
        }
        guard documents != nil || state != nil else { throw WebLibraryError.notALibrary(folder.lastPathComponent) }

        let projectIDs = convertProjects(state?["projects"])
        convertDocuments(documents, blobs: root.appending(path: "blobs", directoryHint: .isDirectory), projectIDs: projectIDs)
        guard let state else { return }
        let names = Dictionary(contents.documents.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        convertAnnotations(state["marginalia"], names: names)
        convertChats(state["chats"], names: names, projectIDs: projectIDs)
        convertTutorSessions(state["tutorSessions"], names: names)
        for (id, page) in state["readingPositions"].object where names[id] != nil {
            if let page = page.int, page >= 1 { contents.readingPositions[id] = page }
        }
        convertSettings(state["settings"])
    }

    private static func read(_ name: String, in folder: URL) throws -> WebJSON? {
        let data: Data
        do { data = try Data(contentsOf: folder.appending(path: name)) }
        catch CocoaError.fileReadNoSuchFile { return nil }
        guard let json = try? WebJSON(data: data), json.isObject else { throw WebLibraryError.damaged(name) }
        return json
    }

    private mutating func skip(_ item: String, _ reason: String, isMissingFile: Bool = false) {
        skipped.append(SkippedItem(item: item, reason: reason, isMissingFile: isMissingFile))
    }

    // MARK: Projects and documents

    private mutating func convertProjects(_ json: WebJSON?) -> Set<String> {
        for (id, project) in Self.sorted(json) {
            guard !id.isEmpty, project.isObject else { skip("A project", "Its record is damaged."); continue }
            contents.projects.append(Project(
                id: id,
                name: project["name"].nonEmptyString ?? "Untitled project",
                createdAt: project["createdAt"].date ?? Self.date(fromID: id) ?? .now,
                folderPath: project["dirPath"].string.flatMap { $0.hasPrefix("/") ? $0 : nil }
            ))
        }
        return Set(contents.projects.map(\.id))
    }

    private mutating func convertDocuments(_ json: WebJSON?, blobs: URL, projectIDs: Set<String>) {
        for (id, document) in Self.sorted(json) {
            let name = document["name"].nonEmptyString ?? "Untitled"
            let item = "Document “\(name)”"
            guard document.isObject else { skip(item, "Its record is damaged."); continue }
            // The web app's own rule for blob names. It also keeps the path inside the blobs folder.
            guard id.wholeMatch(of: /[A-Za-z0-9_\-]+/) != nil else { skip(item, "Its id is not valid."); continue }
            let file = blobs.appending(path: id + ".bin", directoryHint: .notDirectory)
            guard (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
                skip(item, "Its file is missing from the web data.", isMissingFile: true)
                continue
            }
            guard let kind = Self.kind(of: document, named: name, file: file) else {
                skip(item, "Its file type is not supported.")
                continue
            }
            let meta = document["meta"]
            let article = ArticleInfo(url: meta["url"].nonEmptyString, byline: meta["byline"].nonEmptyString, siteName: meta["siteName"].nonEmptyString, excerpt: meta["excerpt"].nonEmptyString)
            contents.documents.append(Document(
                id: id,
                name: name,
                kind: kind,
                // Deleting a project on the web leaves its documents pointing at it.
                projectID: document["projectId"].string.flatMap { projectIDs.contains($0) ? $0 : nil },
                addedAt: document["uploadedAt"].date ?? Self.date(fromID: id) ?? .now,
                article: kind == .web ? article : nil
            ))
            files[id] = file
        }
    }

    private static func kind(of document: WebJSON, named name: String, file: URL) -> DocumentKind? {
        if let kind = document["type"].string.flatMap(DocumentKind.init(rawValue:)) ?? DocumentKind(filename: name) { return kind }
        // Records older than document types were always PDFs.
        guard document["type"].string != nil else { return .pdf }
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: 5)) == Data("%PDF-".utf8) ? .pdf : nil
    }

    // MARK: Annotations

    private mutating func convertAnnotations(_ json: WebJSON, names: [String: String]) {
        for (documentID, list) in json.object.sorted(by: { $0.key < $1.key }) where !list.array.isEmpty {
            guard let name = names[documentID] else {
                skip(Self.count(list.array.count, "annotation"), "Their document was not imported.")
                continue
            }
            var annotations: [Annotation] = []
            var ids = UniqueIDs()
            for (index, item) in list.array.enumerated() {
                let id = ids.next(item["id"].id ?? "margin-\(documentID)-\(index)")
                if let annotation = Self.annotation(item, id: id) {
                    annotations.append(annotation)
                } else {
                    skip("An annotation in “\(name)”", "Its record is damaged.")
                }
            }
            if !annotations.isEmpty { contents.annotations[documentID] = annotations }
        }
    }

    /// Items hold their fields at the top level, inside `selection`, or both, depending on their age.
    private static func annotation(_ item: WebJSON, id: String) -> Annotation? {
        let selection = item["selection"]
        func field<T>(_ key: String, _ read: (WebJSON) -> T?) -> T? { read(selection[key]) ?? read(item[key]) }

        let messages = messages(item["messages"], prefix: id)
        let text = field("text", \.nonEmptyString) ?? ""
        let type = field("type", \.string)
        let action = field("action", \.string)
        let position = item["position"]
        let kind: Annotation.Kind
        switch (type, action) {
        case ("textbox", _): kind = .textBox
        case ("highlight", _): kind = .highlight
        case ("comment", _): kind = .comment
        case (_, let action?) where AssistantAction(rawValue: action) != nil:
            kind = .assistant(AssistantAction(rawValue: action) ?? .explain)
        case (_, "highlight"): kind = .highlight
        case (_, "comment"): kind = .comment
        default:
            // Records from before `type` existed.
            if !messages.isEmpty { kind = .assistant(.explain) }
            else if !text.isEmpty { kind = .highlight }
            else { return nil }
        }

        let rects = (selection["rects"].array.isEmpty ? item["rects"] : selection["rects"]).array.compactMap { rect -> PercentRect? in
            guard let x = rect["left"].double, let y = rect["top"].double,
                  let width = rect["width"].double, let height = rect["height"].double, width > 0, height > 0 else { return nil }
            return PercentRect(x: x, y: y, width: width, height: height)
        }
        return Annotation(
            id: id,
            kind: kind,
            page: max(1, field("page", \.int) ?? 1),
            text: text,
            rects: rects,
            frame: kind == .textBox ? textBoxFrame(position) : nil,
            color: field("color", \.string).flatMap(HighlightColor.init(rawValue:)) ?? .yellow,
            note: field("note", \.nonEmptyString) ?? "",
            prompt: field("customPrompt", \.nonEmptyString),
            messages: messages,
            createdAt: item["createdAt"].date ?? date(fromID: id) ?? .now
        )
    }

    /// The web app stores only the corner; its boxes were 200 by 60 points, sized here against a US Letter page.
    private static func textBoxFrame(_ position: WebJSON) -> PercentRect {
        PercentRect(
            x: min(max(position["x"].double ?? 0, 0), 90),
            y: min(max(position["y"].double ?? 0, 0), 95),
            width: 200 / 612 * 100,
            height: 60 / 792 * 100
        )
    }

    // MARK: Conversations

    private mutating func convertChats(_ json: WebJSON, names: [String: String], projectIDs: Set<String>) {
        for (key, list) in json.object.sorted(by: { $0.key < $1.key }) {
            let messages = Self.messages(list, prefix: key)
            guard !messages.isEmpty else { continue }
            if names[key] != nil {
                contents.chats[.document(key)] = messages
            } else if key.hasPrefix("project-"), projectIDs.contains(String(key.dropFirst("project-".count))) {
                contents.chats[.project(String(key.dropFirst("project-".count)))] = messages
            } else {
                skip("A chat with " + Self.count(messages.count, "message"), "Its project or document was not imported.")
            }
        }
    }

    private static func messages(_ json: WebJSON, prefix: String) -> [ChatMessage] {
        var ids = UniqueIDs()
        return json.array.enumerated().compactMap { index, message in
            guard let role = message["role"].string.flatMap(ChatMessage.Role.init(rawValue:)), let content = message["content"].string else { return nil }
            return ChatMessage(
                id: ids.next(message["id"].id ?? "\(prefix)-\(index)"),
                role: role,
                content: content,
                isHidden: message["hidden"].bool ?? false,
                raw: message["raw"].string,
                createdAt: message["createdAt"].date ?? date(fromID: message["id"].id ?? "") ?? .now
            )
        }
    }

    private mutating func convertTutorSessions(_ json: WebJSON, names: [String: String]) {
        for (documentID, session) in json.object.sorted(by: { $0.key < $1.key }) {
            let messages = Self.messages(session["messages"], prefix: "tutor-" + documentID)
            let chunks = session["chunks"].array.compactMap(\.string)
            // “New session” on the web stores a blank one.
            if session["scope"].nonEmptyString == nil, messages.isEmpty, chunks.isEmpty { continue }
            guard names[documentID] != nil else {
                skip("A tutor session", "Its document was not imported.")
                continue
            }
            let isActive = session["isActive"].bool ?? false
            let isCompleted = session["completed"].bool ?? false
            // Sessions older than phases were always evaluating.
            let phase = session["sessionPhase"].string.flatMap(TutorSession.Phase.init(rawValue:)) ?? .evaluating
            contents.tutorSessions[documentID] = TutorSession(
                phase: isCompleted && !isActive ? .completed : phase,
                isActive: isActive,
                scope: session["scope"].string ?? "",
                depth: session["depth"].string.flatMap(TutorDepth.init(rawValue:)) ?? .comprehension,
                learningGoal: session["learningGoal"].string ?? "",
                baselineKnowledge: session["baselineKnowledge"].string ?? "",
                chunks: chunks,
                currentChunk: min(max(session["currentChunkIndex"].int ?? 0, 0), chunks.count),
                evaluationState: session["evaluationState"].string ?? "",
                messages: messages,
                startedAt: session["startedAt"].date ?? messages.first?.createdAt ?? .now
            )
        }
    }

    // MARK: Settings

    private mutating func convertSettings(_ json: WebJSON) {
        guard json.isObject else { return }
        hasSettings = true
        geminiKey = json["geminiApiKey"].string.flatMap {
            let key = $0.trimmingCharacters(in: .whitespacesAndNewlines)
            return key.isEmpty ? nil : key
        }
        func port(_ key: String, default fallback: Int) -> Int {
            json[key].int.flatMap { (1...65535).contains($0) ? $0 : nil } ?? fallback
        }
        var settings = AppSettings()
        settings.provider = json["llmProvider"].string == "gemini" ? .gemini : .endpoint
        settings.endpoint = json["llmEndpoint"].nonEmptyString ?? settings.endpoint
        settings.endpointModel = json["llmModel"].nonEmptyString ?? settings.endpointModel
        settings.geminiModel = json["geminiModel"].nonEmptyString.map(GeminiModel.current) ?? settings.geminiModel
        settings.spoilerGuardInProjectChat = json["spoilerMode"].bool ?? true
        settings.appearance = json["theme"].string.flatMap(Appearance.init(rawValue:)) ?? .system
        settings.tunnel.isEnabled = json["sshEnabled"].bool ?? false
        settings.tunnel.host = json["sshHost"].string ?? ""
        settings.tunnel.user = json["sshUser"].string ?? ""
        settings.tunnel.port = port("sshPort", default: settings.tunnel.port)
        settings.tunnel.keyPath = json["sshKeyPath"].nonEmptyString ?? settings.tunnel.keyPath
        settings.tunnel.remotePort = port("sshRemotePort", default: settings.tunnel.remotePort)
        settings.tunnel.localPort = port("sshLocalPort", default: settings.tunnel.localPort)
        contents.settings = settings
    }

    // MARK: Helpers

    static func count(_ number: Int, _ noun: String) -> String { "\(number) \(noun)\(number == 1 ? "" : "s")" }

    private static func sorted(_ json: WebJSON?) -> [(String, WebJSON)] {
        (json?.object ?? [:]).sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }

    /// Web ids are, or contain, the time in milliseconds: `margin-1700000000000-x1y2z3`.
    private static func date(fromID id: String) -> Date? {
        id.split(separator: "-").first { $0.count == 13 }.flatMap { Double($0) }.flatMap(WebJSON.date(milliseconds:))
    }
}

/// The web app's time-based ids can repeat within a list. The result depends only on the input, so importing
/// again produces the same ids.
private struct UniqueIDs {
    private var used: Set<String> = []

    mutating func next(_ id: String) -> String {
        var candidate = id
        var suffix = 2
        while !used.insert(candidate).inserted {
            candidate = "\(id)-\(suffix)"
            suffix += 1
        }
        return candidate
    }
}
