/// The web app's steps: 87.5% to 125% in steps of 6.25 points.
enum ArticleTextSize {
    static let range = 0.875...1.25, step = 0.0625

    static func larger(than size: Double) -> Double { min(size + step, range.upperBound) }
    static func smaller(than size: Double) -> Double { max(size - step, range.lowerBound) }
    static func label(_ size: Double) -> String { "\(Int((size * 100).rounded()))%" }
}
