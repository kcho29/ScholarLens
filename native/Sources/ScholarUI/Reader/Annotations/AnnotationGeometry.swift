import PDFKit
import ScholarCore

/// Same rules as `PageGeometry` in the PDF reader; swap for it once both are on main.
///
/// Converts between PDFKit's page space (points, origin at the bottom left, before rotation) and
/// the stored form: percent of the page as shown, origin at the top left.
///
/// Always measured against the page's own crop box, so the margin-crop slider, zoom and view mode
/// never move an annotation.
struct AnnotationGeometry: Sendable, Hashable {
    let box: CGRect
    /// Clockwise, one of 0, 90, 180 and 270.
    let rotation: Int

    init(box: CGRect, rotation: Int = 0) {
        self.box = box
        self.rotation = ((rotation % 360) + 360) % 360
    }

    init(page: PDFPage) {
        let media = page.bounds(for: .mediaBox)
        let crop = page.bounds(for: .cropBox).intersection(media)
        self.init(box: crop.isEmpty ? media : crop, rotation: page.rotation)
    }

    /// Size of the page as shown, in points.
    var displaySize: CGSize {
        rotation % 180 == 0 ? box.size : CGSize(width: box.height, height: box.width)
    }

    /// Percent of the shown page for a point in page space.
    func percentPoint(from point: CGPoint) -> CGPoint {
        guard box.width > 0, box.height > 0 else { return .zero }
        let x = (point.x - box.minX) / box.width
        let y = (point.y - box.minY) / box.height
        let shown = switch rotation {
        case 90: CGPoint(x: y, y: x)
        case 180: CGPoint(x: 1 - x, y: y)
        case 270: CGPoint(x: 1 - y, y: 1 - x)
        default: CGPoint(x: x, y: 1 - y)
        }
        return CGPoint(x: shown.x * 100, y: shown.y * 100)
    }

    /// Page space for a point given in percent of the shown page.
    func pagePoint(fromPercent point: CGPoint) -> CGPoint {
        let u = point.x / 100, v = point.y / 100
        let (x, y) = switch rotation {
        case 90: (v, u)
        case 180: (1 - u, v)
        case 270: (1 - v, 1 - u)
        default: (u, 1 - v)
        }
        return CGPoint(x: box.minX + x * box.width, y: box.minY + y * box.height)
    }

    func percentRect(from rect: CGRect) -> PercentRect {
        let a = percentPoint(from: CGPoint(x: rect.minX, y: rect.minY))
        let b = percentPoint(from: CGPoint(x: rect.maxX, y: rect.maxY))
        return PercentRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    func pageRect(from percent: PercentRect) -> CGRect {
        let a = pagePoint(fromPercent: CGPoint(x: percent.x, y: percent.y))
        let b = pagePoint(fromPercent: CGPoint(x: percent.x + percent.width, y: percent.y + percent.height))
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }
}
