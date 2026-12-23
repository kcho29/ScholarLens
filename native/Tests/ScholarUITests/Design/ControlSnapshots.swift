import AppKit
import SwiftUI
import Testing
@testable import ScholarUI

/// The shared controls on one sheet, for a person to look at. `SCHOLAR_SNAPSHOTS=/some/folder swift test --filter ControlSnapshots`
/// With `SCHOLARLENS_THEME_FONTS` set to a folder of the theme's fonts, the same in its own fonts.
@MainActor @Suite(.enabled(if: ProcessInfo.processInfo.environment["SCHOLAR_SNAPSHOTS"] != nil)) struct ControlSnapshots {
    private struct Sheet: View {
        @State private var tab = 1
        @State private var text = "Attention"

        var body: some View {
            HStack(spacing: 0) {
                ForEach([("Panel", Color.panel), ("Sheet", .sheet), ("Desk", .desk)], id: \.0) { name, surface in
                    VStack(alignment: .leading, spacing: Space.m) {
                        Text(name).font(.screenTitle)
                        Text("Pane title").font(.paneTitle)
                        Text("Document title").font(.documentTitle)
                        Text("Body text with a figure, 1234").font(.bodyText)
                        Text("Yesterday, page 12").font(.meta).foregroundStyle(.secondary)
                        Text("Words from a paper").font(.passage)
                        Button("A link") {}.linkStyle()
                        HStack { buttons }
                        HStack { buttons }.controlSize(.small)
                        HStack { buttons }.controlSize(.large)
                        HStack { buttons }.disabled(true)
                        HStack(spacing: Space.xs) {
                            Button("Find", systemImage: "magnifyingglass") {}.buttonStyle(ToolButtonStyle(isOn: true))
                            Button("Zoom", systemImage: "plus") {}.buttonStyle(ToolButtonStyle())
                            BarDivider()
                            Button("Off", systemImage: "trash") {}.buttonStyle(ToolButtonStyle()).disabled(true)
                        }
                        .labelStyle(.iconOnly)
                        PaneTabs(label: "Tabs", items: [.init("Notes", 0), .init("Document", 1), .init("Tutor", 2)], selection: $tab)
                        TextField("Field", text: $text).plainField()
                        TextField("Field", text: $text).textFieldStyle(.plain).padding(Space.s).fieldFrame(isFocused: true)
                        InlineError(message: "This link could not be opened.")
                        Text("Raised").padding(Space.m).raisedSurface()
                        ProgressView(value: 0.4)
                    }
                    .padding(Space.l)
                    .frame(width: 330)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .background(surface)
                }
            }
        }

        @ViewBuilder private var buttons: some View {
            Button("Save") {}.buttonStyle(PrimaryButtonStyle())
            Button("Cancel") {}.buttonStyle(SecondaryButtonStyle())
            Button("Delete", role: .destructive) {}.buttonStyle(SecondaryButtonStyle())
        }
    }

    @Test(arguments: [false, true]) func pictures(dark: Bool) async throws {
        let hosted = Hosted(Sheet().readableText().tint(.linkText), width: 990, height: 760, dark: dark)
        await hosted.settle()
        let picture = try #require(Picture(of: hosted.host))
        let folder = try #require(ProcessInfo.processInfo.environment["SCHOLAR_SNAPSHOTS"])
        let name = "controls-\(dark ? "dark" : "light")\(Look.fonts == .theme ? "-fonts" : "").png"
        try picture.bitmap.representation(using: .png, properties: [:])?.write(to: URL(filePath: folder).appending(path: name))
        if Look.fonts == .theme { #expect(NSFont.bodyText.fontName.hasPrefix("Figtree"), "The theme's fonts were not found.") }
    }
}
