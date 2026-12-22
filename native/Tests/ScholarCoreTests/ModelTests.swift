import Testing
@testable import ScholarCore

@Test func documentKindComesFromTheExtension() {
    #expect(DocumentKind(filename: "Paper.PDF") == .pdf)
    #expect(DocumentKind(filename: "notes.markdown") == .markdown)
    #expect(DocumentKind(filename: "talk.pptx") == .pptx)
    #expect(DocumentKind(filename: "archive.zip") == nil)
}
