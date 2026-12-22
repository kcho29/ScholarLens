import Foundation
import Testing
@testable import ScholarUI

@Suite struct ReaderSplitTests {
    @Test func thePanelKeepsWithinItsLimitsAndTheWindow() {
        #expect(RailWidth.fitting(380, in: 1000) == 380)
        #expect(RailWidth.fitting(100, in: 1000) == 300 && RailWidth.fitting(900, in: 1400) == 600)
        // The document keeps its least width while it can, and the panel comes back when there is room again.
        #expect(RailWidth.fitting(600, in: 700) == 439)
        #expect(RailWidth.fitting(600, in: 400) == 300)
        #expect(RailWidth.fitting(380, in: 120) == 120 && RailWidth.fitting(380, in: 0) == 0)
    }

    /// NAV-09
    @MainActor @Test func thePanelWidthIsRemembered() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "ScholarLensTests-" + UUID().uuidString).path
        defer { try? FileManager.default.removeItem(atPath: file + ".plist") }
        let defaults = try #require(UserDefaults(suiteName: file))
        let first = LibraryModel(app: AppModel(services: .stub()), defaults: defaults)
        #expect(first.railWidth == 380)
        first.railWidth = 512
        #expect(LibraryModel(app: AppModel(services: .stub()), defaults: defaults).railWidth == 512)
    }
}
