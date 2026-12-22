import Foundation
import ScholarCore
import Testing
@testable import ScholarUI

/// A chat that has outgrown the model goes on with less of its past.
@MainActor @Suite struct ChatRooms {
    private let pages = (1...30).map { "Page \($0) about topic\($0). " + String(repeating: "filler ", count: 200) }

    @Test func forgetsTheOldestFirstAndThenSendsLessText() {
        var history: [ChatMessage] = []
        for index in 0..<4 { history += [ChatMessage(role: .user, content: "Q\(index)"), ChatMessage(role: .assistant, content: "A\(index)")] }
        history.append(ChatMessage(role: .user, content: "Q4"))
        var room = ChatRoom()
        #expect(room.recent(history) == history)
        var sent: [[String]] = [], shares: [Int] = []
        while room.shrink(history) {
            sent.append(room.recent(history).map(\.content))
            shares.append(room.share)
        }
        #expect(sent == [["Q2", "A2", "Q3", "A3", "Q4"], ["Q3", "A3", "Q4"], ["Q4"], ["Q4"], ["Q4"]])
        #expect(shares == [1, 1, 1, 2, 4])
    }

    @Test func aFullChatAnswersAndStaysShort() async throws {
        let f = await ChatFixture(), document = await f.add("a.md", pages), session = await f.open(document)
        let chat = DocumentChat.of(document.id, in: f.app)
        for index in 0..<2 {
            chat.ask("What is topic\(5 + index)?", in: session)
            try await f.answer(index, "Answer \(index)")
            #expect(await f.eventually { f.contents(chat.key).count == 2 * index + 2 })
        }
        chat.ask("What is topic20?", in: session)
        try await f.call(2).feed.finish(throwing: ChatError.contextTooLong)
        let retry = try await f.call(3)
        #expect(retry.request.messages.map(\.content) == ["What is topic6?", "Answer 1", "What is topic20?"])
        // Pages may have gone with a question that is no longer sent, so they are sent afresh.
        #expect(retry.request.context.contains("topic20."))
        // This time the answer runs into the end of the context.
        retry.feed.yield(.text("Half of an ans"))
        #expect(await f.eventually { chat.conversation.reply.text == "Half of an ans" })
        retry.feed.finish(throwing: ChatError.contextTooLong)
        let shorter = try await f.call(4)
        #expect(shorter.request.messages.map(\.content) == ["What is topic20?"] && shorter.request.context == retry.request.context)
        shorter.feed.yield(.text("Whole answer"))
        shorter.feed.finish()
        #expect(await f.eventually { f.contents(chat.key).last == "Whole answer" })
        #expect(f.contents(chat.key).count == 6, "nothing is lost from what the reader sees")

        chat.ask("And topic21?", in: session)
        let next = try await f.call(5).request
        #expect(next.messages.count == 3 && next.messages[0].content == "What is topic20?" && next.context == shorter.request.context, "the next request starts like the one before")
    }

    @Test func aQuestionThatNeverFitsIsReported() async throws {
        let f = await ChatFixture(), document = await f.add("a.md", pages), session = await f.open(document)
        let chat = DocumentChat.of(document.id, in: f.app)
        chat.ask("topic3?", in: session)
        for index in 0..<3 { try await f.call(index).feed.finish(throwing: ChatError.contextTooLong) }
        #expect(await f.eventually { chat.conversation.reply.state == .failed(ChatError.contextTooLong.localizedDescription) })
        #expect(f.chat.calls.count == 3)
    }

    @Test func projectChatsRecoverToo() async throws {
        let f = await ChatFixture(), project = f.app.addProject(name: "P")
        await f.add("a.pdf", pages, kind: .pdf, project: project)
        let chat = ProjectChat.of(project.id, in: f.app)
        chat.ask("topic3?")
        let first = try await f.call(0)
        first.feed.finish(throwing: ChatError.contextTooLong)
        #expect(try await f.call(1).request.context.utf16.count < first.request.context.utf16.count * 2 / 3)
        try await f.answer(1, "ok")
        #expect(await f.eventually { f.contents(chat.key) == ["topic3?", "ok"] })
    }

    @Test func threadsRecoverToo() async throws {
        let m = await Marginalia(), id = m.create()
        #expect(await m.requests(1))
        m.chat.calls[0].feed.yield(.text("One"))
        m.chat.calls[0].feed.finish()
        #expect(await eventually { m.texts(id).count == 2 })
        m.app.marginalia.ask("Why?", in: id, of: "a")
        #expect(await m.requests(2))
        m.chat.calls[1].feed.finish(throwing: ChatError.contextTooLong)
        #expect(await m.requests(3))
        #expect(m.chat.calls[2].request.messages.map(\.content) == ["Why?"])
        m.chat.calls[2].feed.yield(.text("Because."))
        m.chat.calls[2].feed.finish()
        #expect(await eventually { m.texts(id).last == "Because." && m.texts(id).count == 4 })
    }
}
