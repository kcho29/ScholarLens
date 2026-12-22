import AppKit
import ScholarCore

/// Where everything goes on a slide: pictures above text, on a 16:9 card. The view and the picture for vision
/// models both use it, so they agree.
struct SlideLayout: Equatable, Sendable {
    /// Taller than 16:9 only when the content does not fit even at the smallest sizes.
    var size: CGSize
    var pictures: [CGRect] = []
    var text = CGRect.zero
    var fontSize: CGFloat = 20

    static let standardWidth: CGFloat = 900
    static let fullScreenWidth: CGFloat = 1200
    static let largestPicture: CGFloat = 300
    private static let gap: CGFloat = 16
    /// Tried in turn: the tallest picture allowed, and the text size as a part of the largest.
    private static let steps: [(picture: CGFloat, text: CGFloat)] = [(300, 1), (240, 0.9), (190, 0.8), (150, 0.7), (110, 0.65)]
    /// Text this long never fits at the larger sizes, and measuring it takes time.
    private static let longText = 5000

    static func make(for slide: Presentation.Slide, pictureSizes: [CGSize?], width: CGFloat) -> SlideLayout {
        let card = CGSize(width: width, height: (width * 9 / 16).rounded())
        let margin = min(40, max(16, (width * 0.05).rounded()))
        // The slide number sits in the bottom margin.
        let content = CGRect(x: margin, y: margin, width: width - margin * 2, height: card.height - margin - max(margin, 32))
        let largestFont: CGFloat = width > standardWidth ? 24 : 20
        let isLong = slide.paragraphs.reduce(0) { $0 + $1.utf16.count } > longText

        var result = SlideLayout(size: card)
        for step in isLong ? steps.suffix(1) : steps[...] {
            result.fontSize = (largestFont * step.text).rounded()
            let (pictures, picturesHeight) = arrange(pictureSizes, in: content.width, tallest: step.picture)
            let text = SlideText.body(of: slide, fontSize: result.fontSize)
            let textHeight = text.length > 0 ? SlideText.height(of: text, width: content.width) : 0
            let between: CGFloat = picturesHeight > 0 && textHeight > 0 ? 24 : 0
            let total = picturesHeight + between + textHeight
            result.size.height = max(card.height, card.height - content.height + total)
            let spare = max(0, content.height - total)
            // Text is centred in the room under the pictures.
            let top = content.minY + (textHeight > 0 ? 0 : spare / 2)
            result.pictures = pictures.map { $0.offsetBy(dx: content.minX, dy: top) }
            result.text = CGRect(x: content.minX, y: content.minY + picturesHeight + between + spare / 2, width: content.width, height: textHeight)
            if total <= content.height { break }
        }
        return result
    }

    /// Centred rows. One picture may take 80% of the width, several 45% each. None is enlarged.
    private static func arrange(_ sizes: [CGSize?], in width: CGFloat, tallest: CGFloat) -> ([CGRect], height: CGFloat) {
        let widest = width * (sizes.count == 1 ? 0.8 : 0.45)
        let fitted = sizes.map { size -> CGSize in
            // Room for a note that the picture cannot be shown.
            guard let size else { return CGSize(width: min(widest, 220), height: min(tallest, 110)) }
            let scale = min(1, widest / size.width, tallest / size.height)
            return CGSize(width: max(1, size.width * scale), height: max(1, size.height * scale))
        }
        var rows: [[CGSize]] = []
        var used: CGFloat = 0
        for size in fitted {
            if rows.isEmpty || used + gap + size.width > width {
                rows.append([size])
                used = size.width
            } else {
                rows[rows.count - 1].append(size)
                used += gap + size.width
            }
        }
        var frames: [CGRect] = []
        var y: CGFloat = 0
        for row in rows {
            let height = row.map(\.height).max() ?? 0
            var x = (width - row.map(\.width).reduce(0, +) - gap * CGFloat(row.count - 1)) / 2
            for size in row {
                frames.append(CGRect(x: x, y: y + (height - size.height) / 2, width: size.width, height: size.height))
                x += size.width + gap
            }
            y += height + gap
        }
        return (frames, max(0, y - gap))
    }
}

enum SlideText {
    /// The string is the paragraphs joined by line breaks, which find relies on, or a short remark when there are none.
    static func body(of slide: Presentation.Slide, fontSize: CGFloat, ink: NSColor = .labelColor, faint: NSColor = .secondaryLabelColor) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.paragraphSpacing = fontSize * 0.45
        style.lineHeightMultiple = 1.1
        if slide.isUnreadable || (slide.paragraphs.isEmpty && slide.images.isEmpty) {
            style.alignment = .center
            return NSAttributedString(string: slide.isUnreadable ? slide.text : "(Empty slide)", attributes: [
                .font: NSFont.systemFont(ofSize: fontSize), .foregroundColor: faint, .paragraphStyle: style,
            ])
        }
        let title = titleRange(in: slide)
        let result = NSMutableAttributedString()
        for (index, paragraph) in slide.paragraphs.enumerated() {
            let isTitle = title.contains(index)
            let font = isTitle ? NSFont.systemFont(ofSize: (fontSize * 1.35).rounded(), weight: .semibold) : NSFont.systemFont(ofSize: fontSize)
            let end = index < slide.paragraphs.count - 1 ? "\n" : ""
            result.append(NSAttributedString(string: paragraph + end, attributes: [.font: font, .foregroundColor: ink, .paragraphStyle: style]))
        }
        return result
    }

    static func notes(_ notes: String) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.paragraphSpacing = 4
        style.lineHeightMultiple = 1.1
        return NSAttributedString(string: notes, attributes: [.font: NSFont.preferredFont(forTextStyle: .body), .foregroundColor: NSColor.labelColor, .paragraphStyle: style])
    }

    static func height(of text: NSAttributedString, width: CGFloat) -> CGFloat {
        let (storage, layout, container) = textKit(for: text, width: width)
        return withExtendedLifetime(storage) {
            layout.ensureLayout(for: container)
            return layout.usedRect(for: container).height.rounded(.up)
        }
    }

    /// The storage owns the other two, so keep it.
    static func textKit(for text: NSAttributedString, width: CGFloat) -> (NSTextStorage, NSLayoutManager, NSTextContainer) {
        let storage = NSTextStorage(attributedString: text)
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        return (storage, layout, container)
    }

    /// The paragraphs that make up the title, which can come anywhere on the slide.
    static func titleRange(in slide: Presentation.Slide) -> Range<Int> {
        guard let title = slide.title else { return 0..<0 }
        for start in slide.paragraphs.indices where title.hasPrefix(slide.paragraphs[start]) {
            var joined = ""
            for end in start..<slide.paragraphs.count {
                joined += (joined.isEmpty ? "" : " ") + slide.paragraphs[end]
                if joined == title { return start..<(end + 1) }
                if !title.hasPrefix(joined) { break }
            }
        }
        return 0..<0
    }
}
