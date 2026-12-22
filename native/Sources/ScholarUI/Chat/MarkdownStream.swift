import Foundation

/// Turns growing Markdown into blocks. Blocks that later text cannot change are built once and kept;
/// only the unfinished end is built again.
@MainActor
final class MarkdownStream {
    private let pageCount: Int
    private var finished: [MarkdownPiece] = []
    /// The source behind `finished`.
    private var finishedSource: [UInt8] = []

    init(pageCount: Int) { self.pageCount = pageCount }

    /// How many bytes have been built for good. For tests.
    var finishedCount: Int { finishedSource.count }

    func update(_ text: String, isComplete: Bool) -> MarkdownDocument {
        let source = Array(text.utf8)
        // A reference definition can change links anywhere above it, so those need a single pass.
        let hasDefinitions = isComplete && text.contains("]:") && text.contains(#/(?m)^ {0,3}\[[^\]\n]+\]:\s*\S/#)
        if hasDefinitions || !Self.hasPrefix(source, finishedSource) {
            finished = []
            finishedSource = []
        }

        let tail = Array(source[finishedSource.count...])
        let scan = MarkdownScan(tail, isComplete: isComplete)
        var start = 0
        if !hasDefinitions {
            for boundary in BlockSplitter.boundaries(tail, scan, isComplete: isComplete) where boundary > start {
                finished += build(tail, start..<boundary, scan)
                start = boundary
            }
            finishedSource += tail[..<start]
        }

        guard start < tail.count else { return MarkdownDocument(finished) }
        if isComplete { return MarkdownDocument(finished + build(tail, start..<tail.count, scan)) }

        let end = UnfinishedText.visibleEnd(tail, start..<tail.count, scan)
        guard start < end else { return MarkdownDocument(finished) }
        let (protected, formulas) = FormulaToken.protect(tail, range: start..<end, scan: scan)
        let isInFence = scan.fences.last.map { $0.range.upperBound >= end } ?? false
        let healed = isInFence ? protected : UnfinishedText.closeMarkers(protected)
        return MarkdownDocument(finished + MarkdownBuilder.build(healed, formulas: formulas, pageCount: pageCount))
    }

    private static func hasPrefix(_ bytes: [UInt8], _ prefix: [UInt8]) -> Bool {
        guard bytes.count >= prefix.count else { return false }
        return bytes.withUnsafeBytes { all in prefix.withUnsafeBytes { $0.isEmpty || memcmp(all.baseAddress!, $0.baseAddress!, $0.count) == 0 } }
    }

    private func build(_ bytes: [UInt8], _ range: Range<Int>, _ scan: MarkdownScan) -> [MarkdownPiece] {
        let (text, formulas) = FormulaToken.protect(bytes, range: range, scan: scan)
        return MarkdownBuilder.build(text, formulas: formulas, pageCount: pageCount)
    }
}

/// Finds the places where Markdown can be cut without changing its meaning.
enum BlockSplitter {
    static func boundaries(_ bytes: [UInt8], _ scan: MarkdownScan, isComplete: Bool) -> [Int] {
        var result: [Int] = [], position = 0
        var followsBlank = false, hasList = false
        var fences = scan.fences[...], formulas = scan.formulas[...]
        let limit = scan.openFormula ?? bytes.count

        func cut(_ offset: Int) {
            if offset > (result.last ?? 0) { result.append(offset) }
            hasList = false
        }

        while position < limit {
            if let fence = fences.first, fence.range.lowerBound <= position {
                fences.removeFirst()
                if fence.isTopLevel {
                    cut(position)
                    if fence.isClosed { cut(fence.range.upperBound) }
                }
                position = fence.range.upperBound
                followsBlank = false
                continue
            }
            var end = position
            while end < bytes.count, bytes[end] != .newline { end += 1 }
            let hasNewline = end < bytes.count
            let line = bytes[position..<end]
            let next = min(end + 1, bytes.count)

            // Lines inside a display formula belong to it.
            while let formula = formulas.first, formula.range.upperBound <= position { formulas.removeFirst() }
            if let formula = formulas.first, formula.range.lowerBound < position {
                position = next
                followsBlank = false
                continue
            }

            if line.allSatisfy(\.isWhitespace) {
                followsBlank = true
            } else {
                let first = line.first!
                let isIndented = first == .space || first == .tab
                let isList = isListMarker(line, isWhole: hasNewline || isComplete)
                if !isIndented, followsBlank, !(isList && hasList) { cut(position) }
                if isHeading(line), hasNewline || isComplete {
                    cut(position)
                    cut(next)
                } else if isList {
                    hasList = true
                }
                followsBlank = false
            }
            position = next
        }
        return result.filter { $0 <= limit }
    }

    /// A line still being written counts as a list item while it could become one.
    private static func isListMarker(_ line: ArraySlice<UInt8>, isWhole: Bool) -> Bool {
        let trimmed = line.drop { $0 == .space || $0 == .tab }
        guard let first = trimmed.first else { return false }
        var rest: ArraySlice<UInt8>
        if first == .dash || first == .plus || first == .asterisk {
            rest = trimmed.dropFirst()
        } else if first.isDigit {
            rest = trimmed.drop(while: \.isDigit)
            guard let mark = rest.first else { return !isWhole }
            guard mark == .period || mark == .closeParen else { return false }
            rest = rest.dropFirst()
        } else {
            return false
        }
        return rest.first.map(\.isWhitespace) ?? true
    }

    private static func isHeading(_ line: ArraySlice<UInt8>) -> Bool {
        let level = line.prefix { $0 == .hash }.count
        return (1...6).contains(level) && line.dropFirst(level).first == .space
    }
}

/// Decides how much of the unfinished end can be shown without it changing shape a moment later.
enum UnfinishedText {
    static func visibleEnd(_ bytes: [UInt8], _ range: Range<Int>, _ scan: MarkdownScan) -> Int {
        var end = range.upperBound
        if let open = scan.openFormula, open >= range.lowerBound {
            end = open
            while end > range.lowerBound, bytes[end - 1].isWhitespace { end -= 1 }
            guard end > range.lowerBound else { return end }
        }

        let lastLine = lineStart(bytes, before: end, in: range)
        if let fence = scan.fences.last, fence.range.upperBound == bytes.count, !fence.isClosed {
            if !fence.hasCompleteOpening { return lastLine }
            let text = bytes[lastLine..<end].filter { !$0.isWhitespace && $0 != .greater }
            if !text.isEmpty, text.allSatisfy({ $0 == fence.marker }) { end = lastLine }
            return end
        }

        let settled = tableEnd(bytes, range.lowerBound..<end)
        guard settled == end, bytes[end - 1] != .newline else { return settled }
        // "-", "#" or "12." alone could become a list, a heading or an underline for the line above.
        var line = bytes[lastLine..<end].drop { $0.isWhitespace }
        if line.first?.isDigit == true {
            line = line.drop(while: \.isDigit)
            if line.first == .period || line.first == .closeParen { line = line.dropFirst() }
            if line.allSatisfy(\.isWhitespace) { return lastLine }
        } else if line.allSatisfy({ $0.isWhitespace || "-=*_+#>|`~:".utf8.contains($0) }) {
            return lastLine
        }
        return end
    }

    /// Table rows appear whole, and nothing appears until it is known to be a table.
    private static func tableEnd(_ bytes: [UInt8], _ range: Range<Int>) -> Int {
        var starts: [Int] = [], end = range.upperBound
        let isPartial = bytes[end - 1] != .newline
        while end > range.lowerBound {
            let start = lineStart(bytes, before: end, in: range)
            if bytes[start..<end].allSatisfy(\.isWhitespace) { break }
            starts.insert(start, at: 0)
            end = start
        }
        guard let last = starts.last else { return range.upperBound }
        func line(_ index: Int) -> ArraySlice<UInt8> {
            bytes[starts[index]..<(index + 1 < starts.count ? starts[index + 1] : range.upperBound)]
        }
        func isRule(_ line: ArraySlice<UInt8>) -> Bool {
            line.contains(.dash) && line.allSatisfy { $0.isWhitespace || $0 == .dash || $0 == .pipe || $0 == .colon }
        }
        func startsRow(_ line: ArraySlice<UInt8>) -> Bool { line.first { !$0.isWhitespace && $0 != .greater } == .pipe }

        for index in starts.indices.dropFirst() where line(index - 1).contains(.pipe) && isRule(line(index)) {
            if index == starts.count - 1 { return isPartial ? starts[index - 1] : range.upperBound }
            return isPartial ? last : range.upperBound
        }
        if startsRow(line(starts.count - 1)) {
            // A rule being written under its header hides both.
            let isUnderHeader = starts.count > 1 && startsRow(line(starts.count - 2)) && line(starts.count - 1).allSatisfy { $0.isWhitespace || "-|:".utf8.contains($0) }
            return isUnderHeader ? starts[starts.count - 2] : last
        }
        return range.upperBound
    }

    private static func lineStart(_ bytes: [UInt8], before end: Int, in range: Range<Int>) -> Int {
        var i = end - 1
        while i > range.lowerBound, bytes[i - 1] != .newline { i -= 1 }
        return max(i, range.lowerBound)
    }

    private static func trimmed(_ bytes: [UInt8], _ range: Range<Int>) -> Int {
        var end = range.upperBound
        while end > range.lowerBound, bytes[end - 1].isWhitespace { end -= 1 }
        // A list or quote marker left alone by the cut would draw an empty item.
        return end
    }

    /// Closes bold and code that are still being written, and hides half-written links.
    static func closeMarkers(_ text: String) -> String {
        let blockStart = text.range(of: "\n\n", options: .backwards)?.upperBound ?? text.startIndex
        var block = String(text[blockStart...])
        let head = text[..<blockStart]

        if let match = block.firstMatch(of: #/!?\[([^\[\]\n]*)\]\([^()\n]*$/#) {
            let label = String(match.1)
            block.replaceSubrange(match.range, with: label)
        }

        // Odd counts mean one is open. Runs of other lengths do not occur in half-written code spans.
        let ticks = block.matches(of: #/`+/#)
        if let last = ticks.last {
            var index = 0, open: Substring?
            while index < ticks.count {
                let run = ticks[index].output
                if let close = ticks[(index + 1)...].firstIndex(where: { $0.output == run }) { index = close + 1 } else { open = run; break }
            }
            if let open {
                if last.range.upperBound == block.endIndex { block.removeSubrange(last.range) } else { block += open }
                return head + block
            }
        }

        let outsideCode = block.replacing(#/(`+)(?:.|\n)*?\1/#, with: "")
        if outsideCode.ranges(of: "**").count % 2 == 1 {
            while block.last == "*" { block.removeLast() }
            let stillOpen = block.replacing(#/(`+)(?:.|\n)*?\1/#, with: "").ranges(of: "**").count % 2 == 1
            if stillOpen {
                while block.last?.isWhitespace == true { block.removeLast() }
                if block.hasSuffix("**") { block.removeLast(2) } else { block += "**" }
            }
        }
        return head + block
    }
}
