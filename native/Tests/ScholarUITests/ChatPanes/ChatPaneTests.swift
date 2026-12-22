import AppKit
import ScholarCore
import SwiftUI
import Testing
@testable import ScholarUI

@MainActor @Suite(.serialized) struct ChatPanes {
    private struct Panes: View {
        let app: AppModel
        let tab: RailTab
        var body: some View {
            if let session = app.reader {
                Group { if tab == .document { DocumentChatPane(session: session) } else { ProjectChatPane(session: session) } }.environment(app)
            }
        }
    }

    private static let history = [
        ChatMessage(role: .user, content: "How does attention scale?"),
        ChatMessage(role: .assistant, content: "It divides by $\\sqrt{d_k}$ so that the softmax keeps useful gradients, as Attention Is All You Need.pdf, page 1 explains.\n\n- Heads run **in parallel**\n- Cost grows with length"),
    ]

    private func fixture() async throws -> (ChatFixture, Document, Document) {
        let f = await ChatFixture(), p = f.app.addProject(name: "Attention and memory")
        let sections = [DocumentSection(title: "Introduction", startPage: 1, endPage: 1, level: 0, isHeuristic: true), DocumentSection(title: "Model architecture", startPage: 2, endPage: 6, level: 0, isHeuristic: true)]
        let a = await f.add("Attention Is All You Need.pdf", ["one", "two"], sections: sections, project: p)
        let b = await f.add("Neural Turing Machines.md", ["memory"], project: p)
        return (f, a, b)
    }

    @Test(arguments: [RailTab.document, .project], [300.0, 600.0]) func pictures(tab: RailTab, width: Double) async throws {
        for dark in [false, true] {
            let (f, a, _) = try await fixture()
            let name = "chat-\(tab.rawValue)-\(Int(width))-\(dark ? "dark" : "light")"
            let session = await f.open(a)
            let empty = Hosted(Panes(app: f.app, tab: tab), width: width, height: 520, dark: dark)
            await empty.settle()
            empty.snapshot(name + "-empty")

            let project = ProjectChat.of(a.projectID, in: f.app), document = DocumentChat.of(a.id, in: f.app)
            for key in [project.key, document.key] { f.app.setChat(Self.history, for: key) }
            await f.add("A scanned chapter with a long name.pdf", nil, kind: .pdf, project: f.app.projects[0])
            document.choose([1], in: session)
            if tab == .document { document.ask("And memory?", in: session) } else { project.ask("And memory?") }
            try await f.call(0).feed.yield(.text("Memory grows with the *square* of"))
            await empty.settle(12)
            empty.snapshot(name + "-answering")
            try await f.call(0).feed.finish(throwing: ChatError.unreachable("127.0.0.1:1234"))
            await empty.settle(12)
            empty.snapshot(name + "-failed")
            #expect(empty.views(ComposerTextView.self).count == 1)
        }
    }

    @Test(arguments: [false, true]) func sectionList(dark: Bool) async {
        let sections = (0..<9).map { DocumentSection(title: $0 == 4 ? "A heading long enough to need two lines in a narrow list of sections" : "Section \($0)", startPage: $0 + 1, endPage: $0 + 1 + $0 % 3, level: $0 % 3) }
        let view = Hosted(SectionList(sections: sections, chosen: .constant([1, 4])), width: 320, height: 330, dark: dark)
        await view.settle()
        view.snapshot("chat-sections-\(dark ? "dark" : "light")")
        // A popover takes the size its content asks for.
        let many = NSHostingView(rootView: SectionList(sections: Array(repeating: sections[0], count: 300), chosen: .constant([])))
        #expect(many.fittingSize.height > 200 && many.fittingSize.height < 420)
    }

    @Test(arguments: [300.0, 600.0], [300.0, 420, 520]) func theRetryButtonIsNotCutOff(width: Double, height: Double) async throws {
        let (f, a, _) = try await fixture()
        let session = await f.open(a), document = DocumentChat.of(a.id, in: f.app)
        f.app.setChat(Self.history + Self.history.map { ChatMessage(role: $0.role, content: $0.content) }, for: document.key)
        document.ask("And memory?", in: session)
        try await f.call(0).feed.finish(throwing: ChatError.unreachable("127.0.0.1:1234"))
        #expect(await f.eventually { document.conversation.reply.hasFailed })
        // The pane opens on a chat that has already failed.
        let view = Hosted(Panes(app: f.app, tab: .document), width: width, height: height)
        await view.settle(12)
        let scroll = try #require(view.views(NSScrollView.self).max { $0.frame.height < $1.frame.height })
        let content = try #require(scroll.documentView)
        #expect(content.frame.height > scroll.contentView.bounds.height)
        #expect(abs(scroll.contentView.bounds.maxY - content.frame.maxY) < 2)
    }

    @Test func draftsStayWithTheirDocumentAndWaitForText() async throws {
        let f = await ChatFixture(), a = await f.add("a.md", ["A"]), b = await f.add("b.md", nil)
        await f.open(a)
        let view = Hosted(Panes(app: f.app, tab: .document), width: 320, height: 400)
        await view.settle()
        let field = try #require(view.views(ComposerTextView.self).first)
        #expect(field.isEditable)
        field.insertText("half a thought", replacementRange: field.selectedRange())
        await f.open(b)
        await view.settle(10)
        let other = try #require(view.views(ComposerTextView.self).first)
        #expect(other.string.isEmpty && !other.isEditable, "the text of b cannot be read")
        await f.open(a)
        await view.settle(10)
        #expect(view.views(ComposerTextView.self).first?.string == "half a thought")
    }

    /// MAC-16: from the whole-library chat, too, whose place another project's chat must not take.
    @Test func pageLinksOpenTheRightDocument() async throws {
        let (f, a, b) = try await fixture()
        let loose = await f.add("loose.md", ["x"])
        f.app.setChat([Self.history[0], ChatMessage(role: .assistant, content: "Neural Turing Machines, page 1")], for: .wholeLibrary)
        await f.open(loose)
        f.app.reader?.railTab = .project
        let view = Hosted(Panes(app: f.app, tab: .project), width: 320, height: 400)
        func link() -> (ChatTextView, URL, Int)? {
            for text in view.views(ChatTextView.self) {
                let at = (text.string as NSString).range(of: "page 1").location
                if at != NSNotFound, let url = text.textStorage?.attribute(.link, at: at, effectiveRange: nil) as? URL { return (text, url, at) }
            }
            return nil
        }
        for _ in 0..<60 where link() == nil { await view.settle(2) }
        let (text, url, at) = try #require(link())
        #expect(text.textView(text, clickedOnLink: url, at: at))
        #expect(f.app.reader?.document.id == b.id && f.app.reader?.navigation?.page == 1 && f.app.reader?.railTab == .project)
        await view.settle(10)
        #expect(view.views(ChatTextView.self).contains { $0.string.contains("Turing") }, "the chat went away with the link")
        #expect(a.projectID == b.projectID)
    }
}
