import AppKit
import ScholarCore
import SwiftUI

/// Only visible rows ask for a preview. Both metadata and rendering stay off the main thread.
actor CoverStore {
    static let shared = CoverStore()

    private final class Entry { let image: CGImage?; init(_ image: CGImage?) { self.image = image } }
    private let covers = NSCache<NSString, Entry>()

    init() { covers.countLimit = 400 }

    /// Nil for what has no pages to draw, or could not be read.
    func cover(of document: Document, at url: URL, page: Int = 1, isDark: Bool = false) async -> CGImage? {
        guard document.kind == .pdf else { return nil }
        // The date changes when a linked folder brings a newer version of the file.
        let key = "\(url.path)|\(page)|\(isDark ? "d" : "l")|\((try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate?.timeIntervalSince1970 ?? 0)" as NSString
        if let known = covers.object(forKey: key) { return known.image }
        let image = await CoverArtist.shared.draw(url, page: page, isDark: isDark)
        // Scrolled away before its turn, which says nothing about the file.
        if image == nil, Task.isCancelled { return nil }
        covers.setObject(Entry(image), forKey: key)
        return image
    }
}

/// One at a time, so that a long library does not take every core.
private actor CoverArtist {
    static let shared = CoverArtist()
    private static let width: CGFloat = 260

    /// A bounded sample of the file itself. No network, full-library extraction or placeholder paragraphs.
    func excerpt(at url: URL, kind: DocumentKind, page: Int) -> String? {
        guard !Task.isCancelled, kind != .pdf else { return nil }
        let text: String
        if kind == .pptx {
            guard let slide = try? PPTXParser().previewText(ofSlide: page, in: url) else { return nil }
            text = slide
        } else {
            guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
            defer { try? file.close() }
            guard let data = try? file.read(upToCount: 8192), !Task.isCancelled else { return nil }
            let raw = TextDecoder.decode(data, isHTML: kind == .web || kind == .html)
            switch kind {
            case .markdown: text = MarkdownText.visibleText(raw)
            case .web, .html: text = HTMLText.visibleText(raw)
            default: text = raw
            }
        }
        let sample = text.prefix(512).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return sample.isEmpty ? nil : sample
    }

    func draw(_ url: URL, page number: Int, isDark: Bool = false) -> CGImage? {
        guard !Task.isCancelled, let file = CGPDFDocument(url as CFURL), file.isUnlocked, number > 0, number <= file.numberOfPages, let page = file.page(at: number) else { return nil }
        let box = page.getBoxRect(.cropBox), isTurned = page.rotationAngle % 180 != 0
        let size = isTurned ? CGSize(width: box.height, height: box.width) : box.size
        guard size.width > 1, size.height > 1, size.width.isFinite, size.height.isFinite else { return nil }
        let scale = Self.width / size.width, height = min(size.height * scale, Self.width * 3)
        guard let context = CGContext(data: nil, width: Int(Self.width), height: Int(height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: Self.width, height: height)
        let paint: (CGContext) -> Void = { ctx in
            ctx.saveGState()
            ctx.interpolationQuality = .high
            // `getDrawingTransform` never enlarges, so the scale comes first.
            ctx.scaleBy(x: scale, y: scale)
            ctx.concatenate(page.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: size), rotate: 0, preserveAspectRatio: true))
            ctx.drawPDFPage(page)
            ctx.restoreGState()
        }
        if isDark {
            DarkPaper.draw(in: context, rect: rect, content: paint)
        } else {
            context.setFillColor(.white)
            context.fill(rect)
            paint(context)
        }
        return context.makeImage()
    }
}

/// Covers show the actual paper, slide text or opening words of an article. Missing previews use a file icon.
struct DocumentCover: View {
    /// Optional, because a table asks for cells before it gives them their surroundings while it scrolls fast.
    @Environment(AppModel.self) private var app: AppModel?
    @Environment(\.colorScheme) private var colorScheme
    let document: Document
    let width: CGFloat
    var page = 1
    @State private var image: CGImage?
    @State private var excerpt: String?

    private struct Request: Equatable {
        var id: String
        var isReady: Bool
        var revision: Int?
        var page: Int
        var isDark: Bool
        var wantsExcerpt: Bool
    }

    private var height: CGFloat { (width * 1.29).rounded() }

    var body: some View {
        ZStack(alignment: .top) {
            if let image {
                Image(decorative: image, scale: 2)
                    .resizable()
                    .scaledToFill()
                    .frame(width: width, height: height, alignment: .top)
            } else {
                placeholder
            }
        }
        .frame(width: width, height: height, alignment: .top)
        .clipShape(shape)
        .overlay { shape.strokeBorder(Color.border).allowsHitTesting(false) }
        .accessibilityHidden(true)
        .task(id: Request(id: document.id, isReady: app != nil, revision: app?.fileRevisions[document.id], page: page, isDark: colorScheme == .dark, wantsExcerpt: width >= 64)) {
            guard let app else { return }
            let url = app.services.store.fileURL(for: document)
            image = nil
            excerpt = nil
            if document.kind == .pdf {
                let drawn = await CoverStore.shared.cover(of: document, at: url, page: page, isDark: colorScheme == .dark)
                if !Task.isCancelled { image = drawn }
            } else if width >= 64 {
                let sample = await CoverArtist.shared.excerpt(at: url, kind: document.kind, page: page)
                if !Task.isCancelled { excerpt = sample }
            }
        }
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Radius.inner, style: .continuous)
    }

    private var placeholder: some View {
        let kind = document.kind
        let sample = document.article?.excerpt?.isEmpty == false ? document.article?.excerpt : excerpt
        return ZStack {
            Color.panel
            if width >= 64, let sample, !sample.isEmpty {
                VStack(alignment: .leading, spacing: Space.s) {
                    if width >= 92 {
                        HStack(spacing: Space.xs) {
                            Image(systemName: kind.symbol)
                            Text(document.article?.siteName ?? kind.label).lineLimit(1)
                        }
                        .font(.smallButtonText)
                        .foregroundStyle(Color.secondaryText)
                        Hairline()
                    }
                    Text(sample)
                        .font(width < 92 ? .meta : excerptFont)
                        .lineSpacing(1.5)
                        .foregroundStyle(Color.primaryText)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                .padding(width < 92 ? Space.s : Space.m)
            } else {
                Image(systemName: kind.symbol)
                    .font(.system(size: min(30, width * 0.44), weight: .light))
                    .foregroundStyle(Color.secondaryText)
            }
        }
    }

    private var excerptFont: Font {
        switch document.kind {
        case .web, .html: .passage
        case .text: .codeText
        case .pptx: .documentTitle
        default: .bodyText
        }
    }
}

extension Document {
    /// The name without the ending of its file, where the kind already shows.
    var shortName: String {
        let ending = (name as NSString).pathExtension.lowercased()
        guard kind != .web, ["pdf", "txt", "md", "markdown", "html", "htm", "pptx"].contains(ending) else { return name }
        let short = (name as NSString).deletingPathExtension
        return short.isEmpty ? name : short
    }
}
