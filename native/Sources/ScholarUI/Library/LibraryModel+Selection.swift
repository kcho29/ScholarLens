import ScholarCore
import SwiftUI

/// Picking documents among the covers, by mouse and by keyboard.
extension LibraryModel {
    /// The covers as they are laid out: each group starts a row of its own.
    private var visibleGroups: [[LibraryRow]] { showsProjectSections && layout == .covers ? projectSections.map(\.rows) : [rows] }

    /// The documents in the order they are shown.
    var visibleRows: [LibraryRow] { visibleGroups.flatMap(\.self) }

    /// As in Finder: Command adds or takes away one, and Shift takes everything up to here.
    func click(_ id: String, adding: Bool = false, extending: Bool = false) {
        let shown = visibleRows
        if adding {
            selection.formSymmetricDifference([id])
        } else if extending,
                  let from = shown.firstIndex(where: { selection.contains($0.id) }),
                  let to = shown.firstIndex(where: { $0.id == id }) {
            selection = Set(shown[min(from, to)...max(from, to)].map(\.id))
        } else {
            selection = [id]
        }
    }

    /// Left and right follow the order shown. Up and down go to the cover above or below, into the next group at its edge.
    func moveSelection(_ direction: MoveCommandDirection, columns: Int) {
        let groups = visibleGroups.filter { !$0.isEmpty }
        for (group, rows) in groups.enumerated() {
            guard let index = rows.firstIndex(where: { selection.contains($0.id) }) else { continue }
            let column = index % columns, line = index / columns, lastLine = (rows.count - 1) / columns
            let next: LibraryRow? = switch direction {
            case .left: index > 0 ? rows[index - 1] : group > 0 ? groups[group - 1].last : nil
            case .right: index + 1 < rows.count ? rows[index + 1] : group + 1 < groups.count ? groups[group + 1].first : nil
            case .up where line > 0: rows[index - columns]
            case .up where group > 0:
                groups[group - 1][min((groups[group - 1].count - 1) / columns * columns + column, groups[group - 1].count - 1)]
            case .down where line < lastLine: rows[min(index + columns, rows.count - 1)]
            case .down where group + 1 < groups.count: groups[group + 1][min(column, groups[group + 1].count - 1)]
            default: nil
            }
            if let next { selection = [next.id] }
            return
        }
        if let first = groups.first?.first { selection = [first.id] }
    }
}
