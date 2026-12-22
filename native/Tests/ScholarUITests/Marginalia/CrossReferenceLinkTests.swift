import Foundation
import Testing
@testable import ScholarUI

/// Answers about several papers named pages of the others, which were links into the paper being read.
@MainActor @Test func pagesInACrossReferenceLeadToTheDocumentTheyBelongTo() {
    let items = [LinkedDocuments.Item(id: "here", name: "Tidal attention.pdf", pageCount: 8), .init(id: "there", name: "Frozen rhythms.pdf", pageCount: 4)]
    func links(_ text: String, home: String?) -> [String] {
        var found: [String] = []
        for segment in MarkdownDocument.parsed(text, pageCount: 8, documents: LinkedDocuments(items, home: home)).segments {
            guard case .prose(let parts) = segment.content else { continue }
            for part in parts {
                part.enumerateAttribute(.link, in: NSRange(location: 0, length: part.length)) { value, _, _ in
                    if let url = value as? URL { found.append("\(LinkFinder.document(url) ?? "?") \(LinkFinder.page(url) ?? 0)") }
                }
            }
        }
        return found
    }
    #expect(links("You are on page 6. In Frozen rhythms.pdf, page 2, it is a layer.", home: "here") == ["here 6", "there 2"])
    #expect(links("Frozen rhythms.pdf uses it on page 2.\n\n## Here\n\nSee page 5.", home: "here") == ["there 2", "here 5"])
    #expect(links("You are on page 6.", home: nil).isEmpty, "a project chat has no such document")
}
