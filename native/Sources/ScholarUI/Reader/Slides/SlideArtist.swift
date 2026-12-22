import AppKit
import ImageIO
import ScholarCore

/// Decodes pictures and draws whole slides away from the main thread, one at a time to limit memory.
actor SlideArtist {
    private let deck: SlideDeck
    private let thumbnails = NSCache<NSString, CGImage>()

    init(deck: SlideDeck) {
        self.deck = deck
        thumbnails.countLimit = 200
    }

    /// Large enough for a picture at its largest on any slide, on a Retina display.
    private static let shownSize = CGSize(width: SlideLayout.fullScreenWidth * 0.8 * 2, height: SlideLayout.largestPicture * 2)

    /// Sized for the screen. nil when the picture is damaged or of a kind the Mac cannot show, such as EMF.
    func picture(_ index: Int, onSlide number: Int) -> CGImage? {
        guard !Task.isCancelled, let size = deck.pictureSizes[number - 1][index] else { return nil }
        let scale = min(1, Self.shownSize.width / size.width, Self.shownSize.height / size.height)
        return Self.decode(deck.slides[number - 1].images[index].data, longestSide: max(size.width, size.height) * scale)
    }

    /// A light picture of the slide for vision models.
    func png(ofSlide number: Int) -> Data? {
        draw(number, pixelWidth: 1600, isDark: false).flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }

    func thumbnail(ofSlide number: Int, pixelWidth: CGFloat, isDark: Bool) -> CGImage? {
        let key = "\(number) \(pixelWidth) \(isDark)" as NSString
        if let known = thumbnails.object(forKey: key) { return known }
        guard !Task.isCancelled, let image = draw(number, pixelWidth: pixelWidth, isDark: isDark, showsNumber: false, cropsTo16x9: true) else { return nil }
        thumbnails.setObject(image, forKey: key)
        return image
    }

    private func draw(_ number: Int, pixelWidth: CGFloat, isDark: Bool, showsNumber: Bool = true, cropsTo16x9: Bool = false) -> CGImage? {
        guard deck.slides.indices.contains(number - 1) else { return nil }
        let slide = deck.slides[number - 1]
        let layout = SlideLayout.make(for: slide, pictureSizes: deck.pictureSizes[number - 1], width: SlideLayout.standardWidth)
        let height = cropsTo16x9 ? layout.size.width * 9 / 16 : layout.size.height
        // An endless slide is made smaller instead of filling memory.
        let scale = min(pixelWidth / layout.size.width, 4096 / height)
        return autoreleasepool {
            guard let context = CGContext(
                data: nil, width: max(1, Int((layout.size.width * scale).rounded())), height: max(1, Int((height * scale).rounded())), bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) else { return nil }
            context.interpolationQuality = .high
            context.translateBy(x: 0, y: CGFloat(context.height))
            context.scaleBy(x: scale, y: -scale)
            let previous = NSGraphicsContext.current
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
            defer { NSGraphicsContext.current = previous }

            // Fixed colours: semantic ones depend on the appearance of the thread that draws.
            let paper = NSColor(srgbRed: isDark ? 0.12 : 1, green: isDark ? 0.12 : 1, blue: isDark ? 0.12 : 1, alpha: 1)
            let ink = isDark ? NSColor.white : .black, faint = NSColor(white: isDark ? 0.65 : 0.4, alpha: 1)
            paper.setFill()
            CGRect(origin: .zero, size: layout.size).fill()

            for (index, frame) in layout.pictures.enumerated() {
                let image = deck.pictureSizes[number - 1][index] == nil ? nil
                    : Self.decode(slide.images[index].data, longestSide: max(frame.width, frame.height) * scale)
                if let image {
                    context.saveGState()
                    context.translateBy(x: frame.minX, y: frame.maxY)
                    context.scaleBy(x: 1, y: -1)
                    context.draw(image, in: CGRect(origin: .zero, size: frame.size))
                    context.restoreGState()
                } else {
                    faint.withAlphaComponent(0.2).setFill()
                    frame.fill()
                }
            }
            if layout.text.height > 0 {
                Self.draw(SlideText.body(of: slide, fontSize: layout.fontSize, ink: ink, faint: faint), in: layout.text)
            }
            if showsNumber {
                let label = NSAttributedString(string: "\(number) / \(deck.slides.count)", attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: faint])
                let size = label.size()
                label.draw(at: CGPoint(x: layout.size.width - size.width - 14, y: layout.size.height - size.height - 10))
            }
            return context.makeImage()
        }
    }

    private static func draw(_ text: NSAttributedString, in frame: CGRect) {
        let (storage, layout, container) = SlideText.textKit(for: text, width: frame.width)
        withExtendedLifetime(storage) {
            layout.drawGlyphs(forGlyphRange: layout.glyphRange(for: container), at: frame.origin)
        }
    }

    private static func decode(_ data: Data, longestSide: CGFloat) -> CGImage? {
        autoreleasepool {
            guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
            return CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: max(1, Int(longestSide.rounded(.up))),
            ] as CFDictionary)
        }
    }
}
