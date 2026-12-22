import CoreGraphics
import ScholarCore

/// How pages are laid side by side. Pages are 1-based.
enum PageLayout: String, CaseIterable, Sendable {
    case single
    /// 1–2, 3–4, …
    case paired
    /// The cover alone, then 2–3, 4–5, …
    case book

    func spread(containing page: Int, of count: Int) -> ClosedRange<Int> {
        let last = max(1, count)
        let page = min(max(1, page), last)
        let first = switch self {
        case .single: page
        case .paired: page - (page - 1) % 2
        case .book: page == 1 ? 1 : page - page % 2
        }
        let isAlone = self == .single || (self == .book && first == 1)
        return first...(isAlone ? first : min(first + 1, last))
    }

    /// First page of the following spread, or nil on the last one.
    func page(after page: Int, of count: Int) -> Int? {
        let next = spread(containing: page, of: count).upperBound + 1
        return next <= count ? next : nil
    }

    func page(before page: Int, of count: Int) -> Int? {
        let previous = spread(containing: page, of: count).lowerBound - 1
        return previous >= 1 ? spread(containing: previous, of: count).lowerBound : nil
    }

    /// The part of a page left after cropping `percent`, as shown. Spreads lose their inner margins so
    /// the text blocks meet; a single page loses its outside margins, half as much at the sides.
    func visibleArea(of page: Int, croppedBy percent: Double) -> PercentRect {
        let isLeft = switch self {
        case .single: false
        case .paired: page % 2 == 1
        case .book: page % 2 == 0
        }
        return switch self {
        case .single: PercentRect(x: percent / 2, y: percent, width: 100 - percent, height: 100 - percent * 2)
        case .paired, .book: PercentRect(x: isLeft ? 0 : percent, y: 0, width: 100 - percent, height: 100)
        }
    }
}

enum PageZoom: Equatable, Sendable {
    case fitWidth, fitPage
    case scale(CGFloat)

    /// What fitting and pinching may reach.
    static let range: ClosedRange<CGFloat> = 0.2...10
    /// Where the zoom buttons stop, as in the web app.
    static let smallestStep: CGFloat = 0.5
    static let step: CGFloat = 0.2

    static func clamp(_ scale: CGFloat) -> CGFloat { min(max(scale, range.lowerBound), range.upperBound) }
    static func larger(than scale: CGFloat) -> CGFloat { clamp(scale + step) }
    static func smaller(than scale: CGFloat) -> CGFloat { min(scale, max(smallestStep, scale - step)) }
}
