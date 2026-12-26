import AppKit
import CoreImage
import PDFKit
import SwiftUI

/// Renders light PDF pages into Astryx Stone's dark sheet and ink while preserving figure and diagram hues.
enum DarkPaper {
    private static let lightGround = NSColor.lightPDFPaper.cgColor
    private static let darkSheet = NSColor.darkPDFPaper.cgColor
    private static let darkInk = NSColor.darkPDFInk.cgColor

    private static let sheetRGB: (r: CGFloat, g: CGFloat, b: CGFloat) = {
        let c = NSColor.darkPDFPaper.usingColorSpace(.sRGB) ?? NSColor.darkPDFPaper
        return (c.redComponent, c.greenComponent, c.blueComponent)
    }()

    private static let inkRGB: (r: CGFloat, g: CGFloat, b: CGFloat) = {
        let c = NSColor.darkPDFInk.usingColorSpace(.sRGB) ?? NSColor.darkPDFInk
        return (c.redComponent, c.greenComponent, c.blueComponent)
    }()

    /// GPU filter chain that maps light PDF pages (both high-res tiles and PDFKit's low-res fast-scroll previews)
    /// into Astryx Stone's dark sheet and ink while preserving figure hues and sRGB text anti-aliasing.
    static func makeFilters() -> [CIFilter] {
        let bg = sheetRGB, fg = inkRGB
        let linearToSRGB = CIFilter(name: "CILinearToSRGBToneCurve")
        let invert = CIFilter(name: "CIColorInvert")
        let hue = CIFilter(name: "CIHueAdjust", parameters: [kCIInputAngleKey: Double.pi])
        let matrix = CIFilter(name: "CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: fg.r - bg.r, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: fg.g - bg.g, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: fg.b - bg.b, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputBiasVector": CIVector(x: bg.r, y: bg.g, z: bg.b, w: 0),
        ])
        let srgbToLinear = CIFilter(name: "CISRGBToneCurveToLinear")
        return [linearToSRGB, invert, hue, matrix, srgbToLinear].compactMap { $0 }
    }

    /// Applies or removes the GPU dark-paper filter across all visible page layers of a `PDFView`,
    /// leaving drop shadows, text selections, search highlights, and user annotation overlays untouched.
    @MainActor
    static func apply(to pdfView: PDFView, isDark: Bool) {
        if isDark {
            if !pdfView.layerUsesCoreImageFilters { pdfView.layerUsesCoreImageFilters = true }
            if let docView = pdfView.documentView {
                if !docView.layerUsesCoreImageFilters { docView.layerUsesCoreImageFilters = true }
                for subview in docView.subviews {
                    if !subview.layerUsesCoreImageFilters { subview.layerUsesCoreImageFilters = true }
                }
            }
        }
        guard let root = pdfView.documentView?.layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        apply(toLayerTree: root, isDark: isDark)
        CATransaction.commit()
    }

    /// Applies or removes the GPU dark-paper filter on a single `PDFPageView` before it is displayed.
    @MainActor
    static func apply(toPageView view: NSView?, isDark: Bool) {
        guard let view else { return }
        if isDark {
            if !view.layerUsesCoreImageFilters { view.layerUsesCoreImageFilters = true }
            if let docView = view.superview, !docView.layerUsesCoreImageFilters { docView.layerUsesCoreImageFilters = true }
        }
        guard let layer = view.layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        apply(toLayerTree: layer, isDark: isDark)
        CATransaction.commit()
    }

    private static func apply(toLayerTree layer: CALayer, isDark: Bool) {
        if layer.name == "backgroundLayer" || layer.name == "tilesLayer" {
            if layer.name == "backgroundLayer" {
                layer.backgroundColor = lightGround
            }
            let hasFilter = layer.filters?.isEmpty == false
            if isDark != hasFilter {
                layer.filters = isDark ? makeFilters() : nil
            }
            return
        }
        // Never descend into annotation overlays or PDFKit selection/find effect layers.
        if layer.name == "effectsLayer" || layer.name == "debugEffectsLayer" || layer.name == "NSView" { return }
        for sublayer in layer.sublayers ?? [] {
            apply(toLayerTree: sublayer, isDark: isDark)
        }
    }

    static func draw(in context: CGContext, rect: CGRect, content: (CGContext) -> Void) {
        context.saveGState()
        context.beginTransparencyLayer(in: rect, auxiliaryInfo: nil)
        context.setFillColor(lightGround)
        context.fill(rect)
        content(context)
        context.setBlendMode(.difference)
        context.setFillColor(lightGround)
        context.fill(rect)
        context.setBlendMode(.color)
        context.beginTransparencyLayer(in: rect, auxiliaryInfo: nil)
        content(context)
        context.endTransparencyLayer()
        context.setBlendMode(.lighten)
        context.setFillColor(darkSheet)
        context.fill(rect)
        context.setBlendMode(.multiply)
        context.setFillColor(darkInk)
        context.fill(rect)
        context.endTransparencyLayer()
        context.restoreGState()
    }
}

/// Two sheets of paper and a lens over a marked line: the one picture in the app. Line work in the theme's colours, still,
/// and nothing to VoiceOver.
struct PaperDrawing: View {
    var body: some View {
        Canvas { context, _ in
            let line = StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round)

            var back = context
            back.translateBy(x: 52, y: 56)
            back.rotate(by: .degrees(-9))
            let behind = Self.sheet(CGRect(x: -31, y: -41, width: 62, height: 82))
            back.fill(behind, with: .color(.panel))
            back.stroke(behind, with: .color(.faintMark), style: line)

            let front = Self.sheet(CGRect(x: 48, y: 12, width: 66, height: 88))
            context.fill(front, with: .color(.field))
            context.stroke(front, with: .color(.faintMark), style: line)
            Self.bar(context, x: 58, y: 25, width: 30, height: 3, .faintMark)
            for (y, width) in [(36, 46), (44, 42), (52, 46), (76, 46), (84, 28)] as [(CGFloat, CGFloat)] { Self.bar(context, x: 58, y: y, width: width, height: 2, .progressTrack) }
            Self.bar(context, x: 58, y: 62, width: 40, height: 5, .progressFill)

            // The lens hides the lines under it and shows the marked one larger.
            let lens = CGRect(x: 80, y: 46, width: 38, height: 38)
            let glass = Path(ellipseIn: lens)
            context.fill(glass, with: .color(.field))
            var inside = context
            inside.clip(to: glass)
            Self.bar(inside, x: 60, y: 52, width: 50, height: 3, .progressTrack)
            Self.bar(inside, x: 60, y: 60, width: 48, height: 9, .progressFill)
            Self.bar(inside, x: 60, y: 75, width: 50, height: 3, .progressTrack)
            var handle = Path()
            handle.move(to: CGPoint(x: 113, y: 79))
            handle.addLine(to: CGPoint(x: 126, y: 92))
            context.stroke(handle, with: .color(.secondaryText), style: StrokeStyle(lineWidth: 4, lineCap: .round))
            context.stroke(glass, with: .color(.secondaryText), style: StrokeStyle(lineWidth: 2))
        }
        .frame(width: 136, height: 108)
        .accessibilityHidden(true)
    }

    private static func sheet(_ frame: CGRect) -> Path { Path(roundedRect: frame, cornerRadius: Radius.inner, style: .continuous) }

    private static func bar(_ context: GraphicsContext, x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat, _ color: Color) {
        context.fill(Path(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerRadius: height / 2), with: .color(color))
    }
}

/// An empty screen, where there is room for a picture and more than one way on. Panes use `EmptyPane`.
struct EmptyScreen<Actions: View>: View {
    let title: String
    let detail: String
    @ViewBuilder let actions: Actions

    var body: some View {
        VStack(spacing: Space.s) {
            PaperDrawing().padding(.bottom, Space.m)
            Text(title).font(.screenTitle)
            Text(detail).foregroundStyle(.secondary).frame(maxWidth: 360)
            HStack(spacing: Space.s) { actions }.controlSize(.large).fixedSize().padding(.top, Space.m)
        }
        .multilineTextAlignment(.center)
        .padding(Space.l)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // A little above the middle, where the eye rests.
        .padding(.bottom, 48)
    }
}
