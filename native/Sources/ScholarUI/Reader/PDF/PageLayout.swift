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

    /// The part of a page that shows. Cropping takes `percent` off the outside, half as much at the sides. In a spread
    /// the pages can also lose `overlap` percent on the side where they meet, which brings their text together.
    func visibleArea(of page: Int, croppedBy percent: Double, overlap: Double = 0) -> PercentRect {
        // The cover of a book has nothing beside it.
        let inner = self == .book && page == 1 ? percent / 2 : overlap
        let isLeft = switch self {
        case .single: false
        case .paired: page % 2 == 1
        case .book: page % 2 == 0
        }
        return switch self {
        case .single: PercentRect(x: percent / 2, y: percent, width: 100 - percent, height: 100 - percent * 2)
        case .paired, .book: PercentRect(x: isLeft ? percent / 2 : inner, y: percent, width: 100 - percent / 2 - inner, height: 100 - percent * 2)
        }
    }
}

/// How far the two pages of a spread are apart. 0 is the usual gap, more is wider, and less brings them together until they
/// touch and then hides their inner margins.
enum PageDistance {
    static let range: ClosedRange<Double> = -40...20
    /// Half of the usual gap, in points: PDFKit doubles it.
    private static let usual: CGFloat = 10
    private static let touching: Double = -5

    static func valid(_ value: Any?) -> Double {
        guard let value = value as? Double, range.contains(value) else { return 0 }
        return value.rounded()
    }

    static func gap(_ distance: Double) -> CGFloat { max(0, usual * CGFloat(1 + distance / -touching)) }
    /// Percent of each page's width that is hidden where they meet.
    static func overlap(_ distance: Double) -> Double { max(0, touching - distance) }

    static func label(_ distance: Double) -> String {
        let hidden = Int(overlap(distance))
        return hidden > 0 ? "\(hidden)% closer" : distance == 0 ? "Normal" : distance > 0 ? "Wider" : gap(distance) == 0 ? "Touching" : "Narrower"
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
