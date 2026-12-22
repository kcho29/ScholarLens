import AppKit
import ScholarCore
import Testing
@testable import ScholarUI

@Suite struct AnnotationLayoutTests {
    let bounds = CGRect(x: 0, y: 0, width: 800, height: 600)
    let size = CGSize(width: 400, height: 36)

    private func place(_ lines: [CGRect], in bounds: CGRect? = nil) -> CGRect {
        SelectionActionsPlacement.frame(size: size, selection: lines, bounds: bounds ?? self.bounds)
    }

    @Test func coloursAreTheWebApps() throws {
        func rgb(_ color: NSColor) throws -> [Int] {
            let color = try #require(color.usingColorSpace(.sRGB))
            return [color.redComponent, color.greenComponent, color.blueComponent].map { Int(($0 * 255).rounded()) }
        }
        let colours: [HighlightColor] = [.yellow, .green, .blue, .pink]
        #expect(try colours.map { try rgb(HighlightPalette.fill($0)) } == [[255, 235, 59], [129, 199, 132], [100, 181, 246], [244, 143, 177]])
        #expect(try colours.map { try rgb(HighlightPalette.fill($0, active: true)) } == [[255, 215, 0], [76, 175, 80], [66, 165, 245], [233, 30, 99]])
        #expect(try rgb(HighlightPalette.threadFill(active: false)) == [255, 215, 150])
        #expect(try rgb(HighlightPalette.threadFill(active: true)) == [255, 200, 120])
    }

    @Test func theBarGoesBelowThenAboveThenBeside() {
        #expect(place([CGRect(x: 300, y: 100, width: 200, height: 14)]) == CGRect(x: 200, y: 122, width: 400, height: 36))
        #expect(place([CGRect(x: 300, y: 570, width: 200, height: 14)]) == CGRect(x: 200, y: 526, width: 400, height: 36))
        let column = [CGRect(x: 10, y: 0, width: 300, height: 600)]
        #expect(place(column).minX == 318 && !place(column).intersects(column[0]))
    }

    @Test(arguments: [CGRect(x: 0, y: 0, width: 5, height: 5), CGRect(x: 795, y: 595, width: 5, height: 5), CGRect(x: -50, y: 300, width: 900, height: 14), CGRect(x: -900, y: -900, width: 5000, height: 5000), CGRect(x: 0, y: 5000, width: 10, height: 10)])
    func theBarNeverLeavesTheView(selection: CGRect) {
        #expect(bounds.contains(place([selection])))
    }

    @Test func spansOnALineAreJoinedAndLinesAreNot() {
        let spans = [
            PercentRect(x: 30.1, y: 10.2, width: 10, height: 2), PercentRect(x: 10, y: 10, width: 20, height: 2),
            PercentRect(x: 60, y: 10, width: 10, height: 2), PercentRect(x: 10, y: 12.4, width: 20, height: 2),
            PercentRect(x: 10, y: 14, width: 0, height: 2),
        ]
        let merged = PageAnnotations.mergedLines(spans)
        #expect(merged.count == 3)
        #expect(abs(merged[0].width - 30.1) < 1e-9 && abs(merged[0].height - 2.2) < 1e-9)
    }

    @Test func indexingFiveHundredAnnotationsIsQuick() {
        let list = (0..<500).map { Annotation(kind: .highlight, page: $0 % 20, rects: (0..<30).map { PercentRect(x: Double($0), y: 4, width: 0.9, height: 1) }) }
        let time = ContinuousClock().measure { _ = PageAnnotations.index(list) }
        #expect(time < .milliseconds(250))
    }
}
