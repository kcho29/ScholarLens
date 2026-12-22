import Foundation

struct Formula: Equatable, Sendable {
    var latex: String
    var isDisplay: Bool
    /// As written, delimiters included. Shown when the formula cannot be typeset, and used when copying.
    var source: String
}

/// Finds maths, fenced code and code spans in Markdown source, which a Markdown parser alone would
/// mangle (`_` and `\\` inside formulas) or misread. Offsets are UTF-8 positions.
struct MarkdownScan {
    struct Fence {
        var range: Range<Int>
        var isClosed: Bool
        /// Starts in the first column, so it cannot belong to a list or quote.
        var isTopLevel: Bool
        var hasCompleteOpening: Bool
        var marker: UInt8
    }

    private(set) var formulas: [(range: Range<Int>, formula: Formula)] = []
    private(set) var fences: [Fence] = []
    /// Where a formula starts whose end has not been seen.
    private(set) var openFormula: Int?
    /// A code span whose closing backticks have not been seen.
    private(set) var openCodeSpan: (start: Int, ticks: Int)?

    private let bytes: [UInt8]
    private let isComplete: Bool

    /// Longest run of text an unfinished `$` or `$$` may hold back before it is taken literally.
    private static let inlineHold = 200, displayHold = 3000

    init(_ bytes: [UInt8], isComplete: Bool) {
        self.bytes = bytes
        self.isComplete = isComplete
        scan()
    }

    // MARK: Lines and fences

    private mutating func scan() {
        var position = 0
        while position < bytes.count {
            let end = lineEnd(from: position)
            if let opening = fenceOpening(position..<end) {
                position = scanFence(opening, from: position, lineEnd: end)
            } else {
                position = scanInline(from: position, to: end)
            }
        }
    }

    /// The offset just past the newline, or the end of the text.
    private func lineEnd(from start: Int) -> Int {
        var i = start
        while i < bytes.count, bytes[i] != .newline { i += 1 }
        return min(i + 1, bytes.count)
    }

    private struct Opening { var marker: UInt8; var count: Int; var column: Int }

    private func fenceOpening(_ line: Range<Int>) -> Opening? {
        var i = line.lowerBound
        skipContainers(&i, to: line.upperBound)
        guard i < line.upperBound, bytes[i] == .backtick || bytes[i] == .tilde else { return nil }
        let marker = bytes[i], start = i
        while i < line.upperBound, bytes[i] == marker { i += 1 }
        guard i - start >= 3 else { return nil }
        if marker == .backtick, bytes[i..<line.upperBound].contains(.backtick) { return nil }
        return Opening(marker: marker, count: i - start, column: start - line.lowerBound)
    }

    /// Steps over indentation, quote markers and list markers.
    private func skipContainers(_ i: inout Int, to end: Int) {
        while i < end {
            let byte = bytes[i]
            if byte == .space || byte == .tab || byte == .greater { i += 1; continue }
            var j = i
            if byte == .dash || byte == .plus || byte == .asterisk {
                j += 1
            } else {
                while j < end, bytes[j].isDigit { j += 1 }
                guard j > i, j < end, bytes[j] == .period || bytes[j] == .closeParen else { return }
                j += 1
            }
            guard j < end, bytes[j] == .space else { return }
            i = j + 1
        }
    }

    private mutating func scanFence(_ opening: Opening, from start: Int, lineEnd: Int) -> Int {
        let hasCompleteOpening = bytes[lineEnd - 1] == .newline
        var position = lineEnd
        while position < bytes.count {
            let end = self.lineEnd(from: position)
            var i = position
            while i < end, bytes[i] == .space || bytes[i] == .tab || bytes[i] == .greater { i += 1 }
            let run = bytes[i..<end].prefix { $0 == opening.marker }.count
            let rest = bytes[(i + run)..<end]
            if run >= opening.count, rest.allSatisfy(\.isWhitespace) {
                // Until its newline arrives, more text could still turn this into a line of code.
                let isClosed = isComplete || bytes[end - 1] == .newline
                fences.append(Fence(range: start..<end, isClosed: isClosed, isTopLevel: opening.column == 0, hasCompleteOpening: true, marker: opening.marker))
                return end
            }
            position = end
        }
        fences.append(Fence(range: start..<bytes.count, isClosed: isComplete, isTopLevel: opening.column == 0, hasCompleteOpening: hasCompleteOpening, marker: opening.marker))
        return bytes.count
    }

    // MARK: Inline

    /// Scans one line and returns where to continue, which is later than `end` after a formula or code
    /// span that covers several lines.
    private mutating func scanInline(from start: Int, to end: Int) -> Int {
        var i = start
        while i < end {
            switch bytes[i] {
            case .backslash:
                guard i + 1 < bytes.count else {
                    if !isComplete { openFormula = openFormula ?? i }
                    return bytes.count
                }
                switch bytes[i + 1] {
                case .openParen: i = scanDelimited(from: i, close: .closeParen, isDisplay: false)
                case .openBracket: i = scanDelimited(from: i, close: .closeBracket, isDisplay: true)
                default: i += 2
                }
            case .backtick:
                i = scanCodeSpan(from: i)
            case .dollar:
                i = scanDollar(from: i)
            default:
                i += 1
            }
        }
        // Leaving mid-line would lose the start of the next line's fence, so finish the line.
        guard i > end else { return end }
        if i >= bytes.count || bytes[i - 1] == .newline { return min(i, bytes.count) }
        return scanInline(from: i, to: lineEnd(from: i))
    }

    private mutating func scanCodeSpan(from start: Int) -> Int {
        var i = start
        while i < bytes.count, bytes[i] == .backtick { i += 1 }
        let ticks = i - start
        var j = i
        while j < bytes.count, !endsParagraph(at: j) {
            guard bytes[j] == .backtick else { j += 1; continue }
            let run = j
            while j < bytes.count, bytes[j] == .backtick { j += 1 }
            if j - run == ticks { return j }
        }
        if j >= bytes.count, !isComplete {
            openCodeSpan = (start, ticks)
            return bytes.count
        }
        return i
    }

    private mutating func scanDelimited(from start: Int, close: UInt8, isDisplay: Bool) -> Int {
        // `\[` followed by a line break opens a block that may contain blank lines.
        let isBlock = isDisplay && bytes[(start + 2)...].first { $0 != .space }.map { $0 == .newline } ?? true
        var i = start + 2
        while i < bytes.count {
            if !isBlock, endsParagraph(at: i) { return start + 2 }
            if bytes[i] == .backslash, i + 1 < bytes.count {
                if bytes[i + 1] == close {
                    return add(start..<(i + 2), content: (start + 2)..<i, isDisplay: isDisplay) ?? start + 2
                }
                i += 2
            } else {
                i += 1
            }
        }
        return holdOpen(from: start, limit: isDisplay ? Self.displayHold : Self.inlineHold) ?? start + 2
    }

    private mutating func scanDollar(from start: Int) -> Int {
        let next = start + 1
        if next < bytes.count, bytes[next] == .dollar { return scanDoubleDollar(from: start) }
        guard next < bytes.count else { return holdOpen(from: start, limit: Self.inlineHold) ?? next }
        guard !bytes[next].isWhitespace else { return next }
        var i = next
        while i < bytes.count {
            if endsParagraph(at: i) { return next }
            if bytes[i] == .backslash { i += 2; continue }
            if bytes[i] == .dollar {
                let follower = i + 1 < bytes.count ? bytes[i + 1] : nil
                if follower == nil, !isComplete { break }
                if !bytes[i - 1].isWhitespace, follower?.isDigit != true {
                    guard !Self.isPrice(bytes[next..<i]) else { return next }
                    return add(start..<(i + 1), content: next..<i, isDisplay: false) ?? next
                }
            }
            i += 1
        }
        guard !Self.isPrice(bytes[next...]) else { return next }
        return holdOpen(from: start, limit: Self.inlineHold) ?? next
    }

    private mutating func scanDoubleDollar(from start: Int) -> Int {
        let content = start + 2
        var firstLine = content
        while firstLine < bytes.count, bytes[firstLine] == .space { firstLine += 1 }
        // `$$` alone on its line opens a block that may contain blank lines.
        let isBlock = firstLine >= bytes.count || bytes[firstLine] == .newline
        var i = content
        while i < bytes.count {
            if !isBlock, endsParagraph(at: i) { return content }
            if bytes[i] == .backslash { i += 2; continue }
            if bytes[i] == .dollar, i + 1 < bytes.count, bytes[i + 1] == .dollar {
                return add(start..<(i + 2), content: content..<i, isDisplay: true) ?? content
            }
            i += 1
        }
        return holdOpen(from: start, limit: Self.displayHold) ?? content
    }

    private mutating func holdOpen(from start: Int, limit: Int) -> Int? {
        guard !isComplete, bytes.count - start <= limit else { return nil }
        openFormula = start
        return bytes.count
    }

    private mutating func add(_ range: Range<Int>, content: Range<Int>, isDisplay: Bool) -> Int? {
        var latex = String(decoding: bytes[content], as: UTF8.self)
        if latex.contains("\n") {
            // Inside a quotation every line carries its markers, which are not part of the formula.
            let lineStart = bytes[..<range.lowerBound].lastIndex(of: .newline).map { $0 + 1 } ?? 0
            let depth = bytes[lineStart..<range.lowerBound].prefix { $0 == .space || $0 == UInt8(ascii: ">") }.count { $0 == UInt8(ascii: ">") }
            latex = latex.split(separator: "\n", omittingEmptySubsequences: false).enumerated().map { index, line in
                var line = line
                for _ in 0..<(index == 0 ? 0 : depth) {
                    let marked = line.drop { $0 == " " }
                    if marked.first == ">" { line = marked.dropFirst() }
                }
                return line
            }.joined(separator: "\n")
        }
        latex = latex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !latex.isEmpty else { return nil }
        formulas.append((range, Formula(latex: latex, isDisplay: isDisplay, source: String(decoding: bytes[range], as: UTF8.self))))
        return range.upperBound
    }

    /// Whether the newline at `i` is followed by a blank line or a code fence.
    private func endsParagraph(at i: Int) -> Bool {
        guard bytes[i] == .newline else { return false }
        var j = i + 1
        while j < bytes.count, bytes[j] == .space || bytes[j] == .tab || bytes[j] == .return { j += 1 }
        guard j < bytes.count else { return false }
        if bytes[j] == .newline { return true }
        return (bytes[j] == .backtick || bytes[j] == .tilde) && fenceOpening(j..<lineEnd(from: j)) != nil
    }

    /// "$5 and 10$" is money, "$5$" and "$2 \times 3$" are maths. Money starts with an amount and
    /// goes on in words before any mathematical symbol.
    static func isPrice(_ content: ArraySlice<UInt8>) -> Bool {
        guard let first = content.first, first.isDigit else { return false }
        var letters = 0
        for byte in content.drop(while: { $0.isDigit || $0 == .comma || $0 == .period }) {
            if [.backslash, .caret, .underscore, .equals, .openBrace].contains(byte) { return false }
            letters = byte.isLetter || byte >= 0x80 ? letters + 1 : 0
            if letters >= 2 { return true }
        }
        return false
    }
}

extension UInt8 {
    static let newline = UInt8(ascii: "\n"), `return` = UInt8(ascii: "\r"), space = UInt8(ascii: " "), tab = UInt8(ascii: "\t")
    static let backtick = UInt8(ascii: "`"), tilde = UInt8(ascii: "~"), dollar = UInt8(ascii: "$"), backslash = UInt8(ascii: "\\")
    static let openParen = UInt8(ascii: "("), closeParen = UInt8(ascii: ")")
    static let openBracket = UInt8(ascii: "["), closeBracket = UInt8(ascii: "]"), openBrace = UInt8(ascii: "{")
    static let greater = UInt8(ascii: ">"), dash = UInt8(ascii: "-"), plus = UInt8(ascii: "+"), asterisk = UInt8(ascii: "*")
    static let period = UInt8(ascii: "."), comma = UInt8(ascii: ","), hash = UInt8(ascii: "#"), pipe = UInt8(ascii: "|")
    static let caret = UInt8(ascii: "^"), underscore = UInt8(ascii: "_"), equals = UInt8(ascii: "="), colon = UInt8(ascii: ":")

    static let exclamation = UInt8(ascii: "!")

    var isDigit: Bool { self >= UInt8(ascii: "0") && self <= UInt8(ascii: "9") }
    var isLetter: Bool { (self | 0x20) >= UInt8(ascii: "a") && (self | 0x20) <= UInt8(ascii: "z") }
    var isWhitespace: Bool { self == .space || self == .tab || self == .newline || self == .return }
}

/// Stands in for formulas while the Markdown parser runs, using private characters that are taken out of the source first.
enum FormulaToken {
    static let open: Character = "\u{EDD0}", close: Character = "\u{EDD1}"

    static func protect(_ bytes: [UInt8], range: Range<Int>, scan: MarkdownScan) -> (text: String, formulas: [Formula]) {
        var text = "", formulas: [Formula] = [], position = range.lowerBound
        func plain(_ range: Range<Int>) -> String {
            let string = String(decoding: bytes[range], as: UTF8.self)
            guard string.unicodeScalars.contains(where: { $0 == "\u{EDD0}" || $0 == "\u{EDD1}" }) else { return string }
            return String(String.UnicodeScalarView(string.unicodeScalars.map { $0 == "\u{EDD0}" || $0 == "\u{EDD1}" ? "\u{FFFD}" : $0 }))
        }
        for (formulaRange, formula) in scan.formulas where formulaRange.lowerBound >= position && formulaRange.upperBound <= range.upperBound {
            text += plain(position..<formulaRange.lowerBound)
            text += "\(open)\(formulas.count)\(close)"
            formulas.append(formula)
            position = formulaRange.upperBound
        }
        text += plain(position..<range.upperBound)
        return (text, formulas)
    }

    /// Splits text into plain runs and formulas.
    static func split(_ text: String, _ formulas: [Formula]) -> [Part] {
        guard text.contains(open) else { return [.text(text)] }
        var parts: [Part] = [], rest = text[...]
        while let start = rest.firstIndex(of: open), let end = rest[start...].firstIndex(of: close) {
            if start > rest.startIndex { parts.append(.text(String(rest[..<start]))) }
            if let index = Int(rest[rest.index(after: start)..<end]), formulas.indices.contains(index) {
                parts.append(.formula(formulas[index]))
            }
            rest = rest[rest.index(after: end)...]
        }
        if !rest.isEmpty { parts.append(.text(String(rest))) }
        return parts
    }

    enum Part { case text(String), formula(Formula) }

    /// Puts the original source back, for places where maths is not typeset, such as code.
    static func restore(_ text: String, _ formulas: [Formula]) -> String {
        split(text, formulas).map { part in
            switch part {
            case .text(let text): text
            case .formula(let formula): formula.source
            }
        }.joined()
    }
}
