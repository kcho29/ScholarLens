import AppKit
import ScholarCore
import SwiftUI
import Testing
@testable import ScholarUI

/// What VoiceOver finds on every screen.
@MainActor @Suite(.serialized) struct AccessibilityTests {
    /// Set SCHOLAR_SNAPSHOTS to a folder to keep the trees and the pictures.
    private func keep(_ text: String, _ name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["SCHOLAR_SNAPSHOTS"] else { return }
        try Data(text.utf8).write(to: URL(filePath: folder).appending(path: name + ".txt"))
    }

    @Test(arguments: Screens.names) func everyControlSaysWhatItIs(name: String) async throws {
        AccessibleNode.turnOn()
        let screen = try await Screens.make(name)
        defer { screen.close() }
        let hosted = Hosted(screen.view, width: screen.width, height: screen.height)
        await hosted.settle(12)
        let tree = AccessibleNode(hosted.host)
        try keep(tree.text(), "tree-" + name)
        let nodes = tree.all
        #expect(nodes.count { !$0.role.isEmpty } > 2, "the tree is empty")
        for node in nodes where AccessibleNode.controls.contains(node.role) {
            // The parts of a scroll bar are the system's. Text to read only says itself.
            if node.kind.hasPrefix("NSAccessibilityScroller") || node.role == "AXTextArea" && !node.value.isEmpty { continue }
            #expect(!node.label.isEmpty, "\(node.text())")
        }
        for node in nodes where node.role == "AXImage" { #expect(!node.label.isEmpty, "\(node.text())") }
    }

    private func nodes(_ name: String) async throws -> [AccessibleNode] {
        AccessibleNode.turnOn()
        let screen = try await Screens.make(name)
        defer { screen.close() }
        let hosted = Hosted(screen.view, width: screen.width, height: screen.height)
        await hosted.settle(12)
        return AccessibleNode(hosted.host).all
    }

    @Test func rowsSayWhatKindOfDocumentTheyAre() async throws {
        for name in ["library", "reader-documents"] {
            let labels = try await nodes(name).map(\.said)
            #expect(labels.contains("Attention Is All You Need.pdf, PDF document"), "\(name): \(labels)")
            #expect(labels.contains("Week 4.pptx, Presentation"))
        }
    }

    @Test func theCurrentSectionIsSelected() async throws {
        #expect(try await nodes("reader-contents").filter { $0.role == "AXButton" && $0.isSelected }.map(\.label) == ["Contents", "Model architecture, page 2"], "the tab and the section")
    }

    @Test func highlightsNameTheirColor() async throws {
        let said = try await nodes("notes").map(\.said)
        #expect(said.contains { $0.contains("Yellow highlight") }, "\(said)")
        #expect(said.contains("Delete Yellow highlight, page 1"))
    }

    /// VoiceOver and the Tab key go through the controls in this order.
    @Test func readerControlsComeInReadingOrder() async throws {
        let labels = try await nodes("pdf").filter { AccessibleNode.controls.contains($0.role) }.map(\.label)
        let expected = ["Previous page", "Page", "Next page", "Zoom out", "Zoom", "Zoom in", "Find", "Full screen", "Find in document", "Previous match", "Next match", "Done"]
        #expect(labels.filter(expected.contains) == expected)
    }

    @Test func fullScreenControlsStayForThoseWithoutAPointer() async throws {
        let idle = IdleVisibility(startDelay: .milliseconds(5), moveDelay: .milliseconds(5)) { true }
        idle.start()
        try await Task.sleep(for: .milliseconds(60))
        #expect(idle.isVisible)
        idle.finish()
    }
}

extension AccessibleNode {
    fileprivate var said: String { label.isEmpty ? value : label }
}
