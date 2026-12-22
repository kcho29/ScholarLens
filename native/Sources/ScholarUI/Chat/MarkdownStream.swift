import Foundation

/// Turns growing Markdown into blocks. Blocks that later text cannot change are built once and kept;
/// only the unfinished end is built again.
@MainActor
final class MarkdownStream {
    private var linker: PageLinker
    private let unusedLinker: PageLinker
    private var finished: [MarkdownPiece] = []
    /// The source behind `finished`.
    private var finishedSource: [UInt8] = []
    private var cuts: [Int] = []

    init(pageCount: Int, documents: LinkedDocuments = .none) {
        unusedLinker = PageLinker(pageCount: pageCount, documents: documents)
        linker = unusedLinker
    }

    /// How many bytes have been built for good. For tests.
    var finishedCount: Int { finishedSource.count }

    func update(_ text: String, isComplete: Bool) -> MarkdownDocument {
        let source = Array(text.utf8)
        // A reference definition can change links anywhere above it, so those need a single pass.
        let hasDefinitions = isComplete && text.contains("]:") && text.contains(#/(?m)^ {0,3}\[[^\]\n]+\]:\s*\S/#)
        if hasDefinitions || !Self.hasPrefix(source, finishedSource) || (isComplete && !cutsHold(in: source)) {
            finished = []
            finishedSource = []
            cuts = []
            linker = unusedLinker
        }

        let tail = Array(source[finishedSource.count...])
        let scan = MarkdownScan(tail, isComplete: isComplete)
        var start = 0
        if !hasDefinitions {
            for boundary in BlockSplitter.boundaries(tail, scan, isComplete: isComplete) where boundary > start {
                finished += build(tail, start..<boundary, scan)
                start = boundary
                cuts.append(finishedSource.count + boundary)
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
        // What is built here is built again, so it must not change where later references lead.
        var linker = linker
        return MarkdownDocument(finished + MarkdownBuilder.build(healed, formulas: formulas, linker: &linker))
    }

    /// Malformed text can pair up differently once its end is known. Checking this at the end makes sure a
    /// finished answer looks the same as when it is opened again.
    private func cutsHold(in source: [UInt8]) -> Bool {
        cuts.isEmpty || BlockSplitter.boundaries(source, MarkdownScan(source, isComplete: true), isComplete: true).starts(with: cuts)
    }

    private static func hasPrefix(_ bytes: [UInt8], _ prefix: [UInt8]) -> Bool {
        guard bytes.count >= prefix.count else { return false }
        return bytes.withUnsafeBytes { all in prefix.withUnsafeBytes { $0.isEmpty || memcmp(all.baseAddress!, $0.baseAddress!, $0.count) == 0 } }
    }

    private func build(_ bytes: [UInt8], _ range: Range<Int>, _ scan: MarkdownScan) -> [MarkdownPiece] {
        let (text, formulas) = FormulaToken.protect(bytes, range: range, scan: scan)
        return MarkdownBuilder.build(text, formulas: formulas, linker: &linker)
    }
}

/// Finds the places where Markdown can be cut without changing its meaning.
enum BlockSplitter {
    static func boundaries(_ bytes: [UInt8], _ scan: MarkdownScan, isComplete: Bool) -> [Int] {
        var result: [Int] = [], position = 0
        var followsBlank = false, hasList = false
        var fences = scan.fences[...], formulas = scan.formulas[...]
        let limit = min(scan.openFormula ?? bytes.count, scan.openCodeSpan?.start ?? bytes.count)

        func cut(_ offset: Int) {
            if offset > (result.last ?? 0) { result.append(offset) }
            hasList = false
        }

        while position < limit {
            if let fence = fences.first, fence.range.lowerBound <= position {
                fences.removeFirst()
                // More text on its first line could still show that it is not a fence.
                if fence.isTopLevel, fence.hasCompleteOpening || isComplete {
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

    /// Closes emphasis and code that are still being written, and holds back half-written links and markers.
    static func closeMarkers(_ text: String) -> String {
        var bytes = Array(text.utf8)
        var start = bytes.count
        while start > 0, !(start >= 2 && bytes[start - 1] == .newline && bytes[start - 2] == .newline) { start -= 1 }

        struct Opener { var marker: UInt8; var count: Int; var position: Int }
        var openers: [Opener] = [], bracket: Int?, cut: Int?, openTicks = 0
        var i = start
        while i < bytes.count, cut == nil {
            let byte = bytes[i]
            switch byte {
            case .backslash:
                i += 2
            case .backtick:
                let run = bytes[i...].prefix { $0 == .backtick }.count
                var j = i + run, isClosed = false
                while j < bytes.count {
                    let other = bytes[j...].prefix { $0 == .backtick }.count
                    j += max(1, other)
                    if other == run { isClosed = true; break }
                }
                if !isClosed {
                    if i + run == bytes.count { cut = i } else { openTicks = run }
                }
                i = j
            case .newline:
                i += 1
                // Emphasis does not reach from one list item into the next.
                if let next = bytes[i...].first(where: { $0 != .space && $0 != .tab }), next.isDigit || "-*+>#|".utf8.contains(next) { openers = [] }
            case .asterisk, .underscore, .tilde:
                let run = bytes[i...].prefix { $0 == byte }.count
                let before = i > start ? bytes[i - 1] : .space, end = i + run
                var left = run
                if !before.isWhitespace {
                    while left > 0, let top = openers.last, top.marker == byte, top.count <= left {
                        openers.removeLast()
                        left -= top.count
                    }
                }
                if left > 0 {
                    if end == bytes.count {
                        cut = end - left
                    } else if !bytes[end].isWhitespace, !before.isDigit, !before.isLetter, left <= 3, byte != .tilde || left == 2 {
                        openers.append(Opener(marker: byte, count: left, position: i))
                    }
                }
                i = end
            case .openBracket:
                bracket = i > start && bytes[i - 1] == .exclamation ? i - 1 : i
                i += 1
            case .closeBracket:
                i += 1
                guard let open = bracket else { break }
                if i == bytes.count { cut = open; break }
                bracket = nil
                if bytes[i] == .openParen {
                    var depth = 0, j = i
                    while j < bytes.count, bytes[j] != .newline {
                        if bytes[j] == .openParen { depth += 1 }
                        if bytes[j] == .closeParen { depth -= 1; if depth == 0 { break } }
                        j += 1
                    }
                    if j == bytes.count, j - open < 1000 { cut = open }
                    i = j
                }
            case .exclamation where i == bytes.count - 1:
                // Could begin a picture, but far more often ends a sentence.
                i += 1
            default:
                i += 1
            }
        }
        if cut == nil, let bracket, bytes.count - bracket < 120 { cut = bracket }

        if let cut {
            bytes.removeSubrange(cut...)
            openers.removeAll { $0.position >= cut }
            if openTicks > 0, cut == bracket { openTicks = 0 }
        }
        if openTicks > 0 {
            bytes += [UInt8](repeating: .backtick, count: openTicks)
        } else {
            // Closing marks must touch the text before them, and there has to be some.
            while let top = openers.last {
                while bytes.last?.isWhitespace == true { bytes.removeLast() }
                guard top.position + top.count == bytes.count else { break }
                bytes.removeSubrange(top.position...)
                openers.removeLast()
            }
        }
        for opener in openers.reversed() { bytes += [UInt8](repeating: opener.marker, count: opener.count) }

        // What is left of the last line may be nothing but a list marker or an empty checkbox.
        let line = (bytes.lastIndex(of: .newline).map { $0 + 1 } ?? 0)
        if isMarker(bytes[line...]) { bytes.removeSubrange(line...) }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func isMarker(_ line: ArraySlice<UInt8>) -> Bool {
        var rest = line.drop { $0.isWhitespace || $0 == .greater }
        if rest.first?.isDigit == true {
            rest = rest.drop(while: \.isDigit)
            guard rest.isEmpty || rest.first == .period || rest.first == .closeParen else { return false }
            rest = rest.dropFirst()
        } else if let first = rest.first, first == .dash || first == .asterisk || first == .plus {
            rest = rest.dropFirst()
        } else {
            return rest.allSatisfy(\.isWhitespace)
        }
        rest = rest.drop(while: \.isWhitespace)
        if rest.first == .openBracket { rest = rest.dropFirst(3) }
        return rest.allSatisfy(\.isWhitespace)
    }
}
