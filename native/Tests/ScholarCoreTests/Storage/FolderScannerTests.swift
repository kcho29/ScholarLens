import Foundation
import Testing
@testable import ScholarCore

@Suite struct FolderScannerTests {
    let folder: TemporaryFolder
    init() throws { folder = try TemporaryFolder() }

    @Test func listsSupportedFilesAtTheTopLevelOnly() throws {
        for name in ["b10.pdf", "b2.PDF", "notes.markdown", "page.htm", "talk.pptx", "x.txt", "skip.zip", "noextension", ".hidden.pdf", "._b2.pdf", "sub/deep.pdf", "folder.pdf/inside.txt"] {
            try folder.write(name, to: name)
        }
        let files = try FolderScanner.scan(folder.url)
        #expect(files.map(\.name) == ["b2.PDF", "b10.pdf", "notes.markdown", "page.htm", "talk.pptx", "x.txt"])
        #expect(files.map(\.kind) == [.pdf, .pdf, .markdown, .html, .pptx, .text])
        #expect(try String(contentsOf: files[0].url, encoding: .utf8) == "b2.PDF")
    }

    @Test func aScannedFileBecomesADocumentDatedLikeTheFile() throws {
        let url = try folder.write("x", to: "a.txt")
        let date = Date(timeIntervalSince1970: 1_600_000_000)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path(percentEncoded: false))
        let document = try #require(FolderScanner.scan(folder.url).first).document(projectID: "p")
        #expect(document.name == "a.txt" && document.projectID == "p" && document.addedAt == date && document.sourceName == "a.txt")
    }

    @Test func findsAddedAndRemovedFiles() throws {
        try folder.write("1", to: "kept.pdf")
        try folder.write("2", to: "Café.pdf")
        try folder.write("3", to: "renamed.pdf")
        let first = try FolderScanner.scan(folder.url).map { $0.document(projectID: "p") }
        #expect(FolderScanner.changes(from: try FolderScanner.scan(folder.url), existing: first).isEmpty)

        try FileManager.default.removeItem(at: folder.url.appending(path: "Café.pdf"))
        try folder.write("4", to: "new.md")
        var existing = first
        // Renamed inside the app: still the same file.
        let index = try #require(existing.firstIndex { $0.name == "renamed.pdf" })
        existing[index].name = "Better title"
        // Added by hand or from a link: not the folder's to remove, and not duplicated either.
        existing.append(Document(name: "by hand.pdf", kind: .pdf, projectID: "p"))
        existing.append(Document(name: "Article", kind: .web, projectID: "p"))

        let changes = FolderScanner.changes(from: try FolderScanner.scan(folder.url), existing: existing)
        #expect(changes.added.map(\.name) == ["new.md"])
        #expect(changes.removed.map(\.name) == ["Café.pdf"])
    }

    @Test func noticesFilesSavedAgain() throws {
        let edited = try folder.write("1", to: "edited.txt")
        let swapped = try folder.write("1", to: "swapped.txt")
        try folder.write("1", to: "same.txt")
        var existing = try FolderScanner.scan(folder.url).map { $0.document(projectID: "p") }
        existing[0].name = "Renamed in the app"
        // Same name as a file, but added by hand.
        existing.append(Document(name: "edited.txt", kind: .text, projectID: "p"))
        let size: (Document) -> Int64? = { _ in 1 }
        #expect(FolderScanner.changes(from: try FolderScanner.scan(folder.url), existing: existing, storedSize: size).isEmpty)

        func set(_ date: Date, on url: URL) throws {
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path(percentEncoded: false))
        }
        try set(.now.addingTimeInterval(60), on: edited)
        let date = existing[2].addedAt
        try Data("longer".utf8).write(to: swapped)
        try set(date, on: swapped)

        let changes = FolderScanner.changes(from: try FolderScanner.scan(folder.url), existing: existing, storedSize: size)
        #expect(changes.added.isEmpty && changes.removed.isEmpty)
        #expect(changes.changed.map(\.document.id) == [existing[0].id, existing[2].id])
        #expect(changes.changed.map(\.file.name) == ["edited.txt", "swapped.txt"])
    }

    @Test func dismissedFilesStayAwayUntilTheyChange() throws {
        try folder.write("1", to: "a.txt")
        let file = try #require(FolderScanner.scan(folder.url).first)
        func added(_ dismissed: DismissedFile) -> Bool { !FolderScanner.changes(from: [file], existing: [], dismissed: [dismissed]).added.isEmpty }
        #expect(!added(.init(name: "a.txt", modifiedAt: file.modifiedAt, byteCount: 1)))
        #expect(!added(.init(name: "a.txt", modifiedAt: file.modifiedAt)), "its size was not known")
        #expect(added(.init(name: "a.txt", modifiedAt: file.modifiedAt, byteCount: 2)))
        #expect(added(.init(name: "a.txt", modifiedAt: file.modifiedAt.addingTimeInterval(-60), byteCount: 1)))
        #expect(added(.init(name: "b.txt", modifiedAt: file.modifiedAt, byteCount: 1)))
    }

    @Test func namesMatchAcrossUnicodeForms() throws {
        try folder.write("x", to: "Cafe\u{301}.pdf")
        let existing = [Document(name: "Caf\u{e9}.pdf", kind: .pdf, sourceName: "Caf\u{e9}.pdf")]
        #expect(FolderScanner.changes(from: try FolderScanner.scan(folder.url), existing: existing).isEmpty)
    }

    @Test func aFolderThatCannotBeReadIsAnError() throws {
        #expect(throws: FolderScanError.notFound("gone")) { try FolderScanner.scan(folder.url.appending(path: "gone")) }
        let file = try folder.write("x", to: "a.pdf")
        #expect(throws: FolderScanError.notFound("a.pdf")) { try FolderScanner.scan(file) }

        let locked = folder.url.appending(path: "locked")
        try folder.write("x", to: "locked/a.pdf")
        let path = locked.path(percentEncoded: false)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path) }
        #expect(throws: FolderScanError.unreadable("locked")) { try FolderScanner.scan(locked) }
    }

    @Test func aDisconnectedDiskIsRecognised() {
        let papers = URL(filePath: "/Volumes/ScholarLens test disk that is not there/Papers")
        #expect(throws: FolderScanError.volumeNotMounted("Papers")) { try FolderScanner.scan(papers) }
        // What an empty leftover mount point looks like.
        #expect(FolderScanner.isOnMissingVolume(papers, volume: URL(filePath: "/")))
        #expect(!FolderScanner.isOnMissingVolume(papers, volume: URL(filePath: "/Volumes/ScholarLens test disk that is not there")))
        #expect(!FolderScanner.isOnMissingVolume(URL(filePath: "/Users/someone/Papers"), volume: URL(filePath: "/")))
    }

    @Test func aBrokenLinkIsNotTakenForARemovedFile() throws {
        try FileManager.default.createSymbolicLink(at: folder.url.appending(path: "link.pdf"), withDestinationURL: folder.url.appending(path: "missing.pdf"))
        #expect(try FolderScanner.scan(folder.url).map(\.name) == ["link.pdf"])
        let existing = [Document(name: "link.pdf", kind: .pdf, addedAt: .distantPast, sourceName: "link.pdf")]
        #expect(FolderScanner.changes(from: try FolderScanner.scan(folder.url), existing: existing).isEmpty)
    }
}
