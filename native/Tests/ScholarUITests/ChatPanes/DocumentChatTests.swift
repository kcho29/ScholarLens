import Foundation
import ScholarCore
import Testing
@testable import ScholarUI

@MainActor @Suite struct DocumentChats {
    private let long = (1...40).map { "Page \($0) text about topic\($0). " + String(repeating: "filler ", count: 200) }

    @Test func answersAreSavedAndReturnAfterRelaunch() async throws {
        let f = await ChatFixture(), document = await f.add("a.md", ["Alpha beta"])
        let session = await f.open(document), chat = DocumentChat.of(document.id, in: f.app)
        chat.ask("What is alpha?", in: session)
        #expect(f.contents(.document(document.id)) == ["What is alpha?"])
        let request = try await f.call(0).request
        #expect(request.context == "Full document text:\n\n[Page 1]\nAlpha beta" && request.guidance == .open && request.image == nil)
        try await f.answer(0, "A letter.")
        #expect(await f.eventually { f.contents(.document(document.id)).count == 2 })
        await f.app.flush()

        let again = await ChatFixture(f.store)
        #expect(again.contents(.document(document.id)) == ["What is alpha?", "A letter."])
        DocumentChat.of(document.id, in: again.app).clear()
        await again.app.flush()
        #expect(await ChatFixture(f.store).contents(.document(document.id)).isEmpty)
    }

    /// BUG-13 and DCHAT-10: the start never changes, and new pages come with the question that needs them.
    @Test func laterQuestionsKeepTheStartAndAddTheirOwnPages() async throws {
        let f = await ChatFixture(), document = await f.add("long.md", long)
        let session = await f.open(document), chat = DocumentChat.of(document.id, in: f.app)
        for (index, topic) in ["topic7", "topic30", "topic7"].enumerated() {
            chat.ask("Explain \(topic)", in: session)
            try await f.answer(index, "Answer \(index)")
            #expect(await f.eventually { f.contents(chat.key).count == 2 * index + 2 })
        }
        let requests = f.chat.calls.map(\.request)
        #expect(requests[0].context.hasPrefix("Relevant pages of the document:\n\n[Page 1]") && requests[0].context.contains("topic7."))
        #expect(!requests[0].context.contains("topic30"))
        #expect(requests.allSatisfy { $0.context == requests[0].context })
        #expect(requests[1].messages.map(\.content).prefix(2) == ["Explain topic7", "Answer 0"])
        let second = requests[1].messages[2].content
        #expect(second.hasPrefix("More pages") && second.contains("[Page 30]") && second.hasSuffix("Explain topic30"))
        let third = requests[2].messages.map(\.content), expected: [String] = requests[1].messages.map(\.content) + ["Answer 1", "Explain topic7"]
        #expect(third == expected)
        // What the reader sees has no document text in it.
        #expect(f.contents(chat.key)[2] == "Explain topic30")
    }

    @Test func sentTextStartsOverBeforeItOutgrowsSmallModels() {
        let text = DocumentText(pages: (1...60).map { .init(number: $0, text: "topic\($0) " + String(repeating: "word ", count: 1000)) })
        var sent: SentText?
        for number in 1...40 {
            sent = .next(after: sent, text, sections: [], question: ChatMessage(role: .user, content: "topic\(number)?"))
            let everything: String = sent!.context + sent!.additions.values.joined()
            #expect(everything.utf16.count < SentText.limit + 500)
            #expect(everything.contains("topic\(number) "))
        }
    }

    @Test func sectionsLimitWhatIsSentAndAreRemembered() async throws {
        let sections = [DocumentSection(title: "Intro", startPage: 1, endPage: 1, level: 0), DocumentSection(title: "Methods", startPage: 3, endPage: 4, level: 0)]
        let f = await ChatFixture(), document = await f.add("a.md", ["one", "two", "three", "four"], sections: sections), other = await f.add("b.md", ["b"])
        var session = await f.open(document)
        let chat = DocumentChat.of(document.id, in: f.app)
        chat.choose([1], in: session)
        chat.ask("one two?", in: session)
        #expect(try await f.call(0).request.context == "Relevant pages of the document:\n\n[Page 3]\nthree\n\n[Page 4]\nfour")
        try await f.answer(0, "ok")
        #expect(await f.eventually { !chat.conversation.reply.isActive })

        await f.open(other)
        session = await f.open(document)
        #expect(session.activeSections.isEmpty)
        chat.restoreSections(in: session)
        #expect(session.activeSections == [1])

        chat.choose([], in: session)
        chat.ask("one two?", in: session)
        #expect(try await f.call(1).request.context.contains("two"))
    }

    @Test func aPinnedPageDoesNotFollowTheReaderOrSendTheDraft() async throws {
        let sections = [DocumentSection(title: "Opening", startPage: 1, endPage: 1, level: 0)]
        let f = await ChatFixture(), document = await f.add("paper.pdf", ["Alpha", "Beta", " ", "Delta"], sections: sections)
        let session = await f.open(document), chat = DocumentChat.of(document.id, in: f.app)
        chat.conversation.draft = "Question in progress"
        chat.choose([0], in: session)
        session.currentPage = 2
        chat.pinPage(in: session)
        session.currentPage = 3
        chat.pinPage(in: session) // no text on this page
        session.currentPage = 4
        chat.restoreSections(in: session)
        #expect(session.chatPage == 2 && session.activeSections.isEmpty)
        #expect(chat.conversation.draft == "Question in progress" && f.chat.calls.isEmpty)
        chat.ask("What about Delta?", in: session)
        #expect(try await f.call(0).request.context == "Relevant pages of the document:\n\n[Page 2]\nBeta")
        try await f.answer(0, "Beta")
        #expect(await f.eventually { !chat.conversation.reply.isActive })
        chat.choose([0], in: session)
        #expect(session.chatPage == nil && session.chatSections == sections)
        chat.choose([], in: session)
        #expect(session.chatSections.isEmpty && session.chatPage == nil)
    }

    @Test func aChosenSlideLeavesOutThePictureOfAnother() async throws {
        let sections = (1...3).map { DocumentSection(title: "Slide \($0)", startPage: $0, endPage: $0, level: 0) }
        let f = await ChatFixture(), document = await f.add("deck.pptx", ["one", "two", "three"], sections: sections, kind: .pptx), session = await f.open(document)
        let chat = DocumentChat.of(document.id, in: f.app)
        session.renderCurrentPage = { Data([1]) }
        chat.choose([2], in: session)
        chat.ask("A?", in: session)
        let other = try await f.call(0).request
        #expect(other.image == nil && other.messages.last?.content == "A?")
        try await f.answer(0, "ok")
        #expect(await f.eventually { !chat.conversation.reply.isActive })

        // A retry after changing the source decides again.
        chat.choose([0], in: session)
        chat.answerAgain(f.app.chats[chat.key]!.last!, in: session)
        let own = try await f.call(1).request
        #expect(own.image == Data([1]) && own.messages.last?.content == "Currently viewing Slide 1.\n\nA?")
    }

    @Test func aPinnedPageReturnsWhenTheDocumentIsOpenedAgain() async throws {
        let f = await ChatFixture(), document = await f.add("paper.pdf", ["Alpha", "Beta"]), other = await f.add("b.md", ["b"])
        var session = await f.open(document)
        let chat = DocumentChat.of(document.id, in: f.app)
        session.currentPage = 2
        chat.pinPage(in: session)
        await f.open(other)
        session = await f.open(document)
        #expect(session.chatPage == nil && session.sections.isEmpty)
        chat.restoreSections(in: session)
        #expect(session.chatPage == 2)

        chat.choose([], in: session)
        await f.open(other)
        session = await f.open(document)
        chat.restoreSections(in: session)
        #expect(session.chatPage == nil)
    }

    @Test func twoChatsAnswerAtOnceWhileTheReaderMovesBetweenThem() async throws {
        let f = await ChatFixture(), a = await f.add("a.md", ["Alpha"]), b = await f.add("b.md", ["Beta"])
        let first = DocumentChat.of(a.id, in: f.app), second = DocumentChat.of(b.id, in: f.app)
        first.ask("A?", in: await f.open(a))
        _ = try await f.call(0)
        second.ask("B?", in: await f.open(b))
        _ = try await f.call(1)
        #expect(first.conversation.reply.isActive && second.conversation.reply.isActive)
        first.ask("A again?", in: f.app.reader!)
        #expect(f.contents(first.key) == ["A?"], "a second question went out while the first was being answered")
        try await f.answer(0, "for A")
        try await f.answer(1, "for B")
        #expect(await f.eventually { f.contents(first.key).count == 2 && f.contents(second.key).count == 2 })
        #expect(f.contents(first.key) == ["A?", "for A"] && f.contents(second.key) == ["B?", "for B"])
    }

    @Test func deletingTheDocumentEndsItsAnswerForGood() async throws {
        let f = await ChatFixture(), document = await f.add("a.md", ["Alpha"])
        DocumentChat.of(document.id, in: f.app).ask("A?", in: await f.open(document))
        let feed = try await f.call(0).feed
        feed.yield(.text("half"))
        f.app.deleteDocument(document.id)
        #expect(await f.eventually { f.chat.ended == 1 })
        feed.yield(.text(" more"))
        feed.finish()
        try await Task.sleep(for: .milliseconds(50))
        await f.app.flush()
        #expect(f.app.chats.isEmpty)
        #expect(await f.store.load().chats.isEmpty)
    }

    @Test func clearingWhileAnsweringKeepsNothing() async throws {
        let f = await ChatFixture(), document = await f.add("a.md", ["Alpha"]), session = await f.open(document)
        let chat = DocumentChat.of(document.id, in: f.app)
        chat.ask("A?", in: session)
        try await f.call(0).feed.yield(.text("half"))
        #expect(await f.eventually { chat.conversation.reply.state == .streaming })
        chat.clear()
        #expect(await f.eventually { f.chat.ended == 1 })
        #expect(f.contents(chat.key).isEmpty && chat.conversation.reply.state == .idle)
        chat.ask("B?", in: session)
        #expect(try await f.call(1).request.messages.map(\.content) == ["B?"])
    }

    /// BUG-23
    @Test func failuresAreShownButNeverSavedOrSent() async throws {
        let f = await ChatFixture(), document = await f.add("a.md", ["Alpha"]), session = await f.open(document)
        let chat = DocumentChat.of(document.id, in: f.app)
        chat.ask("A?", in: session)
        try await f.call(0).feed.finish(throwing: ChatError.offline)
        #expect(await f.eventually { chat.conversation.reply.hasFailed })
        #expect(f.contents(chat.key) == ["A?"])
        f.app.updateSettings { $0.endpointModel = "other" }
        chat.conversation.reply.retry()
        let retry = try await f.call(1)
        #expect(retry.request.messages.map(\.content) == ["A?"] && retry.settings.endpointModel == "other")
        try await f.answer(1, "ok")
        #expect(await f.eventually { f.contents(chat.key) == ["A?", "ok"] })

        chat.answerAgain(f.app.chats[chat.key]!.last!, in: session)
        #expect(f.contents(chat.key) == ["A?"])
        let again = try await f.call(2).request
        #expect(again.messages.map(\.content) == ["A?"] && again.context == retry.request.context)

        // Without a new answer the old one stays, whether it was stopped or failed.
        chat.conversation.reply.stop()
        #expect(f.contents(chat.key) == ["A?", "ok"] && chat.conversation.reply.state == .idle && f.app.errorMessage == nil)
        chat.answerAgain(f.app.chats[chat.key]!.last!, in: session)
        try await f.call(3).feed.finish(throwing: ChatError.offline)
        #expect(await f.eventually { f.contents(chat.key) == ["A?", "ok"] })
        #expect(f.app.errorMessage?.contains("kept") == true && !chat.conversation.reply.hasFailed)
    }

    @Test func aQuestionStoppedBeforeTheFirstWordCanBeSentAgain() async throws {
        let f = await ChatFixture(), document = await f.add("a.md", ["one two"]), session = await f.open(document)
        let chat = DocumentChat.of(document.id, in: f.app)
        chat.ask("A?", in: session)
        _ = try await f.call(0)
        chat.conversation.reply.stop()
        #expect(f.contents(chat.key) == ["A?"])
        chat.answerLast(in: session)
        #expect(try await f.call(1).request.messages.map(\.content) == ["A?"])
        try await f.answer(1, "ok")
        #expect(await f.eventually { f.contents(chat.key) == ["A?", "ok"] })
        chat.answerLast(in: session)
        #expect(f.chat.calls.count == 2)

        let project = ProjectChat.of(nil, in: f.app)
        project.ask("B?")
        _ = try await f.call(2)
        project.conversation.reply.stop()
        project.answerLast()
        try await f.answer(3, "ok")
        #expect(await f.eventually { f.contents(project.key) == ["B?", "ok"] })
    }

    @Test func aDocumentWithoutTextIsNotPresentedAsRead() async throws {
        let f = await ChatFixture(), document = await f.add("scan.pdf", ["", " "], kind: .pdf), session = await f.open(document)
        let chat = DocumentChat.of(document.id, in: f.app)
        chat.ask("A?", in: session)
        let blind = try await f.call(0).request
        #expect(blind.context.contains("no readable text") && blind.image == nil && blind.messages.last?.content == "A?")
        try await f.answer(0, "ok")
        #expect(await f.eventually { !chat.conversation.reply.isActive })
        session.renderCurrentPage = { Data([1]) }
        chat.ask("B?", in: session)
        let seen = try await f.call(1).request
        #expect(seen.image == Data([1]) && seen.messages.last?.content == "Currently viewing Page 1.\n\nB?")
    }

    @Test func slidesSendTheirPictureUnlessItFailsOrIsRefused() async throws {
        let f = await ChatFixture(), document = await f.add("deck.pptx", ["one", "two", "three"], kind: .pptx), session = await f.open(document)
        let chat = DocumentChat.of(document.id, in: f.app)
        session.currentPage = 3
        session.renderCurrentPage = { Data([3]) }
        chat.ask("A?", in: session)
        session.currentPage = 1
        let first = try await f.call(0)
        #expect(first.request.image == Data([3]) && first.request.messages.last?.content == "Currently viewing Slide 3.\n\nA?")
        // A model that cannot see still answers.
        first.feed.finish(throwing: ChatError.imagesUnsupported)
        let second = try await f.call(1).request
        #expect(second.image == nil && second.messages == first.request.messages)
        try await f.answer(1, "ok")
        #expect(await f.eventually { f.contents(chat.key) == ["A?", "ok"] })

        session.renderCurrentPage = { nil }
        chat.ask("B?", in: session)
        #expect(try await f.call(2).request.image == nil)
        #expect(try await f.call(2).request.messages[0].content == "Currently viewing Slide 3.\n\nA?")
    }
}
