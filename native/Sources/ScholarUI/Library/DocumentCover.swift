import AppKit
import ScholarCore
import SwiftUI

/// First pages of PDFs, drawn once in the background.
@MainActor
final class CoverStore {
    static let shared = CoverStore()

    private final class Entry { let image: CGImage?; init(_ image: CGImage?) { self.image = image } }
    private let covers = NSCache<NSString, Entry>()

    init() { covers.countLimit = 400 }

    /// Nil for what has no pages to draw, or could not be read.
    func cover(of document: Document, at url: URL) async -> CGImage? {
        guard document.kind == .pdf else { return nil }
        // The date changes when a linked folder brings a newer version of the file.
        let key = "\(url.path)|\((try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate?.timeIntervalSince1970 ?? 0)" as NSString
        if let known = covers.object(forKey: key) { return known.image }
        let image = await CoverArtist.shared.draw(url)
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

    func draw(_ url: URL) -> CGImage? {
        guard !Task.isCancelled, let file = CGPDFDocument(url as CFURL), file.isUnlocked, let page = file.page(at: 1) else { return nil }
        let box = page.getBoxRect(.cropBox), isTurned = page.rotationAngle % 180 != 0
        let size = isTurned ? CGSize(width: box.height, height: box.width) : box.size
        guard size.width > 1, size.height > 1, size.width.isFinite, size.height.isFinite else { return nil }
        let scale = Self.width / size.width, height = min(size.height * scale, Self.width * 3)
        guard let context = CGContext(data: nil, width: Int(Self.width), height: Int(height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(.white)
        context.fill(CGRect(x: 0, y: 0, width: Self.width, height: height))
        context.interpolationQuality = .high
        // `getDrawingTransform` never enlarges, so the scale comes first.
        context.scaleBy(x: scale, y: scale)
        context.concatenate(page.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: size), rotate: 0, preserveAspectRatio: true))
        context.drawPDFPage(page)
        return context.makeImage()
    }
}

/// A document as an object: its first page, or a cover set in type for what has none.
struct DocumentCover: View {
    /// Optional, because a table asks for cells before it gives them their surroundings while it scrolls fast.
    @Environment(AppModel.self) private var app: AppModel?
    let document: Document
    let width: CGFloat
    @State private var image: CGImage?

    private struct Request: Equatable {
        var id: String
        var isReady: Bool
        var revision: Int?
    }

    private var height: CGFloat { (width * 1.3).rounded() }
    private var isSmall: Bool { width < 60 }

    var body: some View {
        ZStack(alignment: .top) {
            if let image {
                Image(decorative: image, scale: 2).resizable().scaledToFill().frame(width: width, height: height, alignment: .top)
            } else {
                typeset
            }
        }
        .frame(width: width, height: height, alignment: .top)
        .clipShape(shape)
        .overlay { shape.strokeBorder(.primary.opacity(0.14), lineWidth: isSmall ? 0.5 : 1) }
        .shadow(color: .black.opacity(isSmall ? 0.12 : 0.2), radius: isSmall ? 1 : 5, y: isSmall ? 0.5 : 2)
        .accessibilityHidden(true)
        .task(id: Request(id: document.id, isReady: app != nil, revision: app?.fileRevisions[document.id])) {
            guard let app else { return }
            let url = app.services.store.fileURL(for: document)
            let drawn = await CoverStore.shared.cover(of: document, at: url)
            if !Task.isCancelled { image = drawn }
        }
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: isSmall ? 2 : 4, style: .continuous) }

    @ViewBuilder private var typeset: some View {
        ZStack(alignment: .topLeading) {
            document.kind.coverColor
            if isSmall {
                Image(systemName: document.kind.symbol)
                    .font(.system(size: width * 0.42))
                    .foregroundStyle(.white.opacity(0.92))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(alignment: .leading, spacing: Space.s) {
                    Text(document.shortName).font(.system(size: 9, weight: .medium)).lineLimit(5).multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Image(systemName: document.kind.symbol).font(.system(size: 10))
                }
                .foregroundStyle(.white)
                .padding(7)
            }
        }
    }
}

extension DocumentKind {
    /// Bindings in cloth: muted, far enough apart to tell at a glance, and all dark enough for white type.
    var coverColor: Color {
        switch self {
        case .pdf: Color(red: 0.36, green: 0.39, blue: 0.42)
        case .text: Color(red: 0.40, green: 0.36, blue: 0.45)
        case .markdown: Color(red: 0.23, green: 0.36, blue: 0.52)
        case .html: Color(red: 0.18, green: 0.42, blue: 0.47)
        case .pptx: Color(red: 0.62, green: 0.31, blue: 0.20)
        case .web: Color(red: 0.15, green: 0.40, blue: 0.36)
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
