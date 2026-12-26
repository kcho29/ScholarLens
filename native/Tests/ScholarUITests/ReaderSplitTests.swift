import Foundation
import ScholarCore
import Testing
@testable import ScholarUI

@Suite struct ReaderSplitTests {
    @Test func thePanelKeepsWithinItsLimitsAndTheWindow() {
        #expect(RailWidth.fitting(380, in: 1000) == 380)
        #expect(RailWidth.fitting(100, in: 1000) == 300 && RailWidth.fitting(900, in: 1400) == 600)
        // The document keeps its least width while it can, and the panel comes back when there is room again.
        #expect(RailWidth.fitting(600, in: 900) == 300)
        #expect(RailWidth.fitting(600, in: 1050) == 1050 - RailWidth.document - Shell.divider)
        #expect(RailWidth.fitting(600, in: 400) == 300)
        #expect(RailWidth.fitting(380, in: 120) == 120 && RailWidth.fitting(380, in: 0) == 0)
    }

    /// NAV-09
    @MainActor @Test func thePanelWidthIsRemembered() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "ScholarLensTests-" + UUID().uuidString).path
        defer { try? FileManager.default.removeItem(atPath: file + ".plist") }
        let defaults = try #require(UserDefaults(suiteName: file))
        let first = LibraryModel(app: AppModel(services: .stub()), defaults: defaults)
        #expect(first.railWidth == 344)
        first.railWidth = 512
        #expect(LibraryModel(app: AppModel(services: .stub()), defaults: defaults).railWidth == 512)
    }

    @Test func bothDividersLeaveThePaperEnoughRoom() {
        for width in stride(from: CGFloat(900), through: 2000, by: 3) {
            for preferences in [(CGFloat(210), CGFloat(300)), (240, 344), (420, 600)] {
                let both = width >= RailWidth.threeColumnMinimum
                let left = both ? SidebarWidth.fitting(preferences.0, in: width, besideRail: true) + Shell.divider : 0
                let right = RailWidth.fitting(preferences.1, in: width - left)
                #expect(RailWidth.range.contains(right))
                #expect(width - left - right - Shell.divider >= min(width - RailWidth.range.lowerBound - Shell.divider, RailWidth.document))
                let justSidebar = SidebarWidth.fitting(preferences.0, in: width, besideRail: false)
                #expect(width - justSidebar - Shell.divider >= 600)
            }
        }
    }

    @MainActor @Test func aNarrowWindowPrioritizesTheRequestedToolAndRestoresBoth() async throws {
        let f = try LibraryFixture()
        await f.library.start()
        f.library.isWindowActive = true
        let paper = Document(name: "Paper.pdf", kind: .pdf)
        await f.app.addDocument(paper, data: Data())
        f.app.open(paper)
        let menu = CommandCenter(app: f.app, library: f.library)
        #expect(f.library.showsSidebar && !f.library.showsRail)
        menu.run(.notes)
        #expect(f.library.showsSidebar && f.library.showsRail)
        f.library.isCompactReader = true
        #expect(!f.library.showsSidebar && f.library.showsRail)
        menu.run(.sidebarPages)
        #expect(f.library.showsSidebar && !f.library.showsRail)
        #expect(menu.isChosen(.sidebarPages) == true)
        menu.run(.documentChat)
        #expect(!f.library.showsSidebar && f.library.showsRail)
        #expect(menu.isChosen(.sidebarPages) == false && menu.isChosen(.documentChat) == true)
        f.library.isCompactReader = false
        #expect(f.library.showsSidebar && f.library.showsRail)
        f.app.reader?.isFullScreen = true
        #expect(!f.library.showsSidebar && !f.library.showsRail)
        menu.run(.notes)
        #expect(!f.library.showsSidebar && f.library.showsRail)
        f.app.reader?.isFullScreen = false
        #expect(f.library.showsSidebar && f.library.showsRail)
        f.library.isCompactReader = true
        f.app.closeReader()
        #expect(f.library.showsSidebar && !f.library.showsRail)
    }
}
