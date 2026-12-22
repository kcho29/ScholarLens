import AppKit
import PDFKit
import QuartzCore
import ScholarCore
import Testing
@testable import ScholarUI

/// MAC-26. Prints how long the reader takes to answer, on the main thread and until the page is drawn.
/// `SCHOLARLENS_PERF=1 swift test -c release -Xswiftc -enable-testing --filter LatencyTests`
/// `SCHOLARLENS_PERF_PDF=<path>` measures a real paper instead of the made-up one.
extension WholeWindow { @MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["SCHOLARLENS_PERF"] != nil)) struct LatencyTests {
    private let clock = ContinuousClock()

    private func report(_ name: String, _ times: [Duration]) {
        let sorted = times.sorted().map { $0 / .milliseconds(1) }
        guard let last = sorted.last else { return }
        func text(_ value: Double) -> String { String(format: "%.1f", value) }
        print("PERF \(name): median \(text(sorted[sorted.count / 2])) ms, slowest \(text(last)) ms, \(sorted.count) times")
    }

    @Test func reader() async throws {
        let given = ProcessInfo.processInfo.environment["SCHOLARLENS_PERF_PDF"].map { URL(fileURLWithPath: $0) }
        let line = "Attention lets a model weigh every word of the input when it writes the next one, which costs time."
        let file = try given ?? TestPDF.make((1...500).map { page in "Page \(page).\n" + Array(repeating: line, count: 40).joined(separator: "\n") })
        let w = try await WholeWindowHost()
        let document = try await w.add(file)

        var opening: [Duration] = []
        for _ in 0..<5 {
            let start = clock.now
            w.app.open(document)
            while w.overlays.isEmpty || w.app.reader?.pageCount ?? 0 == 0 { try await Task.sleep(for: .milliseconds(1)) }
            w.host.displayIfNeeded()
            opening.append(clock.now - start)
            try await w.ready(document)
            w.app.closeReader()
            await w.wait()
        }
        report("open until the page is there", opening)

        let session = try await w.open(document), view = try #require(w.pdfView)
        print("PERF \(session.pageCount) pages")
        var turning: [Duration] = []
        for _ in 0..<min(60, session.pageCount - 1) {
            let page = session.currentPage, start = clock.now
            session.commands?.perform(.nextPage)
            while session.currentPage == page, clock.now - start < .seconds(1) { await Task.yield() }
            w.host.layoutSubtreeIfNeeded()
            w.host.displayIfNeeded()
            CATransaction.flush()
            turning.append(clock.now - start)
            try await Task.sleep(for: .milliseconds(30))
        }
        report("turn a page", turning)

        let scroll = try #require(view.documentView?.enclosingScrollView)
        session.go(to: 1)
        await w.wait()
        var frames: [Duration] = []
        for _ in 0..<240 {
            let start = clock.now, clip = scroll.contentView
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: clip.bounds.minY + (clip.isFlipped ? 40 : -40)))
            scroll.reflectScrolledClipView(clip)
            w.host.layoutSubtreeIfNeeded()
            w.host.displayIfNeeded()
            CATransaction.flush()
            frames.append(clock.now - start)
            try await Task.sleep(for: .milliseconds(4))
        }
        report("one frame of scrolling", frames)
        await w.close()
    }
} }
