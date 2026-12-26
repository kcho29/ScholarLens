import ScholarCore
import SwiftUI

/// The library as papers on a desk: real first-page previews beside quiet file-type sheets.
struct CoverGrid: View {
    @Environment(LibraryModel.self) private var library
    @State private var columns = 1

    private static let cover: CGFloat = 132
    private static let inset = Space.l
    private static let columnGap = Space.l
    private static let rowGap = Space.l + Space.xs

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    if let project = library.scopeProject {
                        ProjectBar(project: project).padding(.horizontal, -Self.inset)
                    } else if library.showsShelf {
                        ReadingShelf().padding(.horizontal, -Self.inset)
                    }
                    if library.showsProjectSections {
                        ForEach(library.projectSections) { section in
                            projectSection(section)
                        }
                    } else {
                        grid(for: library.rows, showsProjectBadge: library.scopeProject == nil)
                    }
                }
                .padding(.horizontal, Self.inset)
                .padding(.top, Space.xs)
                .padding(.bottom, Space.xl)
                .background { Color.clear.contentShape(.rect).onTapGesture { library.selection = [] } }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                columns = max(1, Int((width - 2 * Self.inset + Self.columnGap) / (Self.cover + Self.columnGap)))
            }
            .focusable()
            .focusEffectDisabled()
            .onMoveCommand { direction in
                library.moveSelection(direction, columns: columns)
                if let id = library.selection.first { proxy.scrollTo(id) }
            }
        }
        .onDeleteCommand { library.confirmDeletingSelection() }
        .onKeyPress(.return) {
            guard let first = library.selectedDocuments.first else { return .ignored }
            library.open(first.id)
            return .handled
        }
        .onKeyPress(.space) {
            guard !library.selection.isEmpty else { return .ignored }
            library.quickLook(library.selectedDocuments)
            return .handled
        }
        .onKeyPress(keys: ["a"]) { press in
            guard press.modifiers == .command else { return .ignored }
            library.selection = Set(library.rows.map(\.id))
            return .handled
        }
    }

    private func projectSection(_ section: LibraryModel.ProjectSection) -> some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(spacing: Space.s) {
                Image(systemName: section.project == nil ? "tray" : section.project?.folderPath == nil ? "folder" : "externaldrive")
                    .font(.bodyText)
                    .foregroundStyle(Color.secondaryText)
                    .accessibilityHidden(true)
                Text(section.title)
                    .font(.paneTitle)
                    .foregroundStyle(Color.primaryText)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Text(section.rows.count, format: .number)
                    .font(.meta)
                    .monospacedDigit()
                    .foregroundStyle(Color.secondaryText)
                    .padding(.horizontal, Space.xs + Space.xxs)
                    .padding(.vertical, Space.xxs)
                    .background(Color.quietFill, in: Capsule(style: .circular))
                Spacer(minLength: Space.s)
                if let project = section.project {
                    Button { library.scope = .project(project.id) } label: {
                        HStack(spacing: Space.xxs) {
                            Text("Open project")
                            Image(systemName: "arrow.right").font(.meta).accessibilityHidden(true)
                        }
                        .font(.smallButtonText)
                        .foregroundStyle(Color.secondaryText)
                    }
                    .buttonStyle(ToolButtonStyle())
                } else {
                    Button {
                        library.present(.newProject(moving: section.rows.map(\.id)))
                    } label: {
                        Label("New project from unfiled", systemImage: "folder.badge.plus")
                            .font(.smallButtonText)
                            .foregroundStyle(Color.secondaryText)
                    }
                    .buttonStyle(ToolButtonStyle())
                }
            }
            grid(for: section.rows, showsProjectBadge: false)
        }
    }

    private func grid(for rows: [LibraryRow], showsProjectBadge: Bool) -> some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: Self.cover), spacing: Self.columnGap, alignment: .top)],
            alignment: .leading,
            spacing: Self.rowGap
        ) {
            ForEach(rows) { row in
                CoverTile(
                    row: row,
                    savedPage: library.app.readingPositions[row.id],
                    width: Self.cover,
                    isSelected: library.selection.contains(row.id),
                    showsProjectBadge: showsProjectBadge
                ) {
                    let keys = NSEvent.modifierFlags
                    library.click(row.id, adding: keys.contains(.command), extending: keys.contains(.shift))
                }
                .id(row.id)
            }
        }
    }
}

private struct CoverTile: View {
    @Environment(LibraryModel.self) private var library
    let row: LibraryRow
    let savedPage: Int?
    let width: CGFloat
    let isSelected: Bool
    var showsProjectBadge = false
    let select: () -> Void
    @State private var isHovering = false

    var body: some View {
        let display = ReadingDisplay(row: row, savedPage: savedPage)
        let isPaper = row.document.kind == .pdf
        VStack(alignment: .leading, spacing: Space.s) {
            DocumentCover(document: row.document, width: width)
                .background {
                    if isPaper {
                        RoundedRectangle(cornerRadius: Radius.inner, style: .continuous)
                            .fill(Color.raised)
                            .elevation(.low)
                    }
                }
                .overlay {
                    if isSelected {
                        RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                            .strokeBorder(Color.actionFill, lineWidth: 2)
                            .padding(-Space.xs)
                    } else if isHovering {
                        RoundedRectangle(cornerRadius: Radius.inner, style: .continuous)
                            .strokeBorder(Color.controlBorder, lineWidth: 1)
                    }
                }
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(row.document.shortName)
                    .font(.documentTitle)
                    .foregroundStyle(Color.primaryText)
                    .lineLimit(2)
                HStack(spacing: Space.xs + Space.xxs) {
                    if row.document.kind != .pdf {
                        Text(row.document.kind.shortBadge)
                            .font(.meta.weight(.medium))
                            .foregroundStyle(Color.secondaryText)
                            .padding(.horizontal, Space.xs + 1)
                            .padding(.vertical, 1)
                            .background(Color.quietFill, in: Capsule(style: .circular))
                            .fixedSize()
                    }
                    if let fraction = display.fraction {
                        ProgressBar(value: fraction)
                            .frame(width: 32)
                    }
                    Text(display.coverText)
                        .font(.meta)
                        .monospacedDigit()
                        .foregroundStyle(Color.secondaryText)
                        .lineLimit(1)
                        .layoutPriority(1)
                }
                if showsProjectBadge, !row.projectName.isEmpty {
                    HStack(spacing: Space.xxs) {
                        Image(systemName: "folder")
                            .font(.system(size: 9, weight: .medium))
                            .accessibilityHidden(true)
                        Text(row.projectName)
                            .font(.meta)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .foregroundStyle(Color.secondaryText)
                    .padding(.horizontal, Space.xs + Space.xxs)
                    .padding(.vertical, Space.xxs)
                    .background(Color.quietFill, in: Capsule(style: .circular))
                    .padding(.top, Space.xxs)
                }
            }
        }
        .frame(width: width, alignment: .topLeading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        .onHover { isHovering = $0 }
        .onDrag { DraggedDocument(id: row.id).itemProvider }
        .simultaneousGesture(TapGesture(count: 2).onEnded { library.open(row.id) })
        .simultaneousGesture(TapGesture().onEnded { select() })
        .contextMenu {
            // On one of several selected documents, the menu is for all of them.
            DocumentActions(documents: isSelected ? library.selectedDocuments : [row.document])
        }
        .help(row.name)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(row.name), \(row.document.kind.label)")
        .accessibilityValue(display.accessibleValue)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { library.open(row.id) }
    }
}

/// Covers or a list.
struct LayoutSwitch: View {
    @Environment(LibraryModel.self) private var library

    var body: some View {
        @Bindable var library = library
        PaneTabs(
            label: "Layout",
            items: [.init("Covers", LibraryModel.Layout.covers), .init("List", .list)],
            selection: $library.layout
        )
        .frame(width: 124)
        .help("Show documents as covers or a list")
    }
}
