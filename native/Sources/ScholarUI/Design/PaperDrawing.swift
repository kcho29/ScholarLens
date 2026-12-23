import SwiftUI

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
