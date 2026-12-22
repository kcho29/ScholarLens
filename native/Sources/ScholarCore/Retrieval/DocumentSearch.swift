import Foundation

/// Keyword search across documents, used when a project is too large to send whole.
public enum DocumentSearch {
    public struct Source: Sendable, Hashable {
        public var id: String
        public var name: String
        public var text: DocumentText
        /// Where the reader stopped, if known. Used only when Spoiler Guard applies.
        public var lastReadPage: Int?
        public init(id: String, name: String, text: DocumentText, lastReadPage: Int? = nil) {
            self.id = id
            self.name = name
            self.text = text
            self.lastReadPage = lastReadPage
        }
    }

    public struct Match: Sendable, Hashable {
        public var documentID: String
        public var documentName: String
        public var page: Int
        /// The passage, with "..." where the page continues.
        public var text: String
        /// One point per keyword found, plus half a point when it appears as a whole word.
        public var score: Double
        public var keywords: [String]
    }

    /// The best passages, highest score first. Passages overlap by half so a match is never cut in two.
    public static func search(_ query: String, in sources: [Source], maxResults: Int = 5, windowSize: Int = 800) -> [Match] {
        search(Keywords(query, ignoring: stopWords).terms, in: sources, maxResults: maxResults, windowSize: windowSize)
    }

    /// Passages about a selected phrase. Short terms such as "BN" count when there is nothing longer to look for.
    static func passages(about selection: String, in sources: [Source]) -> [Match] {
        let keywords = Keywords(selection, ignoring: stopWords)
        return search((keywords.isEmpty ? Keywords(selection, ignoring: stopWords, minimumLength: 2) : keywords).terms, in: sources, maxResults: 5, windowSize: 800)
    }

    private static func search(_ keywords: [String], in sources: [Source], maxResults: Int, windowSize: Int) -> [Match] {
        guard !keywords.isEmpty, windowSize > 1 else { return [] }
        let matches = sources.flatMap { source in
            source.text.pages.flatMap { matchesOnPage($0, of: source, keywords: keywords, windowSize: windowSize) }
        }
        return Array(bestFirst(matches).prefix(max(0, maxResults)))
    }

    /// Search results as they are shown to the model.
    public static func format(_ matches: [Match]) -> String {
        matches.enumerated()
            .map { "[Source \($0.offset + 1): \($0.element.documentName), Page \($0.element.page)]\n\($0.element.text)" }
            .joined(separator: "\n\n---\n\n")
    }

    private static func matchesOnPage(_ page: DocumentText.Page, of source: Source, keywords: [String], windowSize: Int) -> [Match] {
        let text = UTF16Text(page.text)
        var matches: [Match] = []
        for start in stride(from: 0, to: text.count, by: windowSize / 2) {
            let end = min(start + windowSize, text.count)
            let window = text.slice(start, end)
            let index = KeywordIndex(window.string)
            var score = 0.0
            var found: [String] = []
            for keyword in keywords where index.contains(keyword) {
                score += index.wholeWordCount(keyword) > 0 ? 1.5 : 1
                if !found.contains(keyword) { found.append(keyword) }
            }
            guard score > 0 else { continue }
            let excerpt = (start > 0 ? "..." : "") + window.trimmed().string + (end < text.count ? "..." : "")
            matches.append(Match(documentID: source.id, documentName: source.name, page: page.number, text: excerpt, score: score, keywords: found))
        }
        var seen: Set<[UInt16]> = []
        return bestFirst(matches).filter { seen.insert(UTF16Text($0.text).prefix(100).units).inserted }
    }

    /// Ties keep document order.
    private static func bestFirst(_ matches: [Match]) -> [Match] {
        matches.enumerated()
            .sorted { ($1.element.score, $0.offset) < ($0.element.score, $1.offset) }
            .map(\.element)
    }

    private static let stopWords = Set("""
        a an the is are was were be been being have has had do does did will would could should may might must shall \
        can need dare ought used to of in for on with at by from as into through during before after above below \
        between under again further then once here there when where why how all each few more most other some such no \
        nor not only own same so than too very just and but if or because until while what which who this that these \
        those i me my myself we our ours ourselves you your yours yourself he him his himself she her hers herself it \
        its itself they them their theirs themselves
        """.split(separator: " ").map(String.init))
}
