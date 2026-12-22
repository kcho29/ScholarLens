import Foundation
import ScholarCore
import Synchronization
import Testing
@testable import ScholarUI

@MainActor private func eventually(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<200 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return condition()
}

@MainActor private final class Request {
    let reply = StreamingReply()
    var saved: [ChatMessage] = []
    var feeds: [AsyncThrowingStream<ChatEvent, Error>.Continuation] = []
    let ended = Mutex(0)

    @discardableResult func start() -> Bool {
        reply.start({ [self] in
            let (events, feed) = AsyncThrowingStream<ChatEvent, Error>.makeStream()
            feed.onTermination = { _ in self.ended.withLock { $0 += 1 } }
            feeds.append(feed)
            return events
        }) { self.saved.append($0) }
    }
}

@MainActor @Suite struct StreamingReplies {
    @Test func finishes() async {
        let request = Request(), id = { request.reply.messageID }
        request.start()
        #expect(request.reply.state == .waiting)
        for character in "Hello **there**, 안녕 👋🏽" { request.feeds[0].yield(.text(String(character))) }
        #expect(await eventually { request.reply.state == .streaming })
        let before = id()
        request.feeds[0].finish()
        #expect(await eventually { request.reply.state == .finished })
        #expect(request.saved.map(\.content) == ["Hello **there**, 안녕 👋🏽"])
        #expect(request.saved.map(\.id) == [before] && request.saved.map(\.role) == [.assistant])
    }

    @Test func stoppingKeepsWhatArrivedAndEndsTheRequest() async {
        let request = Request()
        request.start()
        request.feeds[0].yield(.text("Half an "))
        #expect(await eventually { request.reply.state == .streaming })
        request.feeds[0].yield(.text("answer"))
        await Task.yield()
        request.reply.stop()
        #expect(request.reply.state == .stopped)
        #expect(request.saved.count == 1 && request.saved[0].content.hasPrefix("Half an "))
        #expect(await eventually { request.ended.withLock { $0 } == 1 })
        request.feeds[0].yield(.text("late"))
        request.reply.stop()
        try? await Task.sleep(for: .milliseconds(40))
        #expect(request.saved.count == 1 && !request.reply.text.contains("late"))
    }

    @Test func stoppingBeforeAnyTextSavesNothing() {
        let request = Request()
        request.start()
        request.reply.stop()
        #expect(request.saved.isEmpty && request.reply.state == .stopped)
    }

    @Test func failuresAreNotSavedAndCanBeRetried() async {
        let request = Request()
        request.start()
        request.feeds[0].yield(.text("Part"))
        request.feeds[0].finish(throwing: ChatFailure())
        #expect(await eventually { if case .failed = request.reply.state { true } else { false } })
        #expect(request.saved.isEmpty && request.reply.text == "Part")
        request.reply.retry()
        #expect(request.reply.state == .waiting && request.reply.text.isEmpty)
        request.feeds[1].yield(.text("Whole"))
        request.feeds[1].finish()
        #expect(await eventually { request.reply.state == .finished })
        #expect(request.saved.map(\.content) == ["Whole"])
    }

    @Test func anEmptyAnswerIsAFailure() async {
        let request = Request()
        request.start()
        request.feeds[0].yield(.text(" \n"))
        request.feeds[0].finish()
        #expect(await eventually { if case .failed = request.reply.state { true } else { false } })
        #expect(request.saved.isEmpty)
    }

    @Test func aSecondQuestionWaitsForTheFirst() {
        let request = Request()
        #expect(request.start())
        #expect(!request.start())
        #expect(request.feeds.count == 1)
    }

    @Test func cutOffAnswersAreMarkedUntilTheNextOne() async {
        let request = Request()
        request.start()
        request.feeds[0].yield(.text("Long"))
        request.feeds[0].yield(.cutOff)
        request.feeds[0].finish()
        #expect(await eventually { request.reply.state == .finished })
        #expect(request.reply.isCutOff && request.saved.count == 1)
        request.start()
        #expect(!request.reply.isCutOff)
    }

    @Test func wholeSnapshotsReplaceEachOther() async {
        let request = Request()
        request.start()
        request.feeds[0].yield(.replace("One.\n\nTw"))
        request.feeds[0].yield(.replace("One.\n\nTwo"))
        request.feeds[0].finish()
        #expect(await eventually { request.reply.state == .finished })
        #expect(request.saved.map(\.content) == ["One.\n\nTwo"])
    }

    @Test func twoChatsAnswerAtOnceAndEachKeepsItsOwn() async {
        let model = AppModel(services: .stub())
        await model.load()
        var feeds: [AsyncThrowingStream<ChatEvent, Error>.Continuation] = []
        for id in ["a", "b"] {
            model.conversations[.document(id)].reply.start({
                let (events, feed) = AsyncThrowingStream<ChatEvent, Error>.makeStream()
                feeds.append(feed)
                return events
            }) { [unowned model] in model.setChat([$0], for: .document(id)) }
        }
        feeds[1].yield(.text("for b"))
        feeds[0].yield(.text("for a"))
        feeds[1].finish()
        feeds[0].finish()
        #expect(await eventually { model.chats.count == 2 })
        #expect(model.chats[.document("a")]?.map(\.content) == ["for a"])
        #expect(model.chats[.document("b")]?.map(\.content) == ["for b"])
    }

    @Test func deletingAChatEndsItsAnswerForGood() async {
        let model = AppModel(services: .stub())
        await model.load()
        let project = model.addProject(name: "P")
        let document = Document(name: "a.txt", kind: .text)
        #expect(await model.addDocument(document, data: Data()))
        let kept = Annotation(kind: .highlight, page: 1), removed = Annotation(kind: .highlight, page: 1)
        model.setAnnotations([kept, removed], for: document.id)

        var ended: [ConversationID: Request] = [:]
        func ask(_ id: ConversationID) -> Request {
            let request = Request()
            ended[id] = request
            model.conversations[id].reply.start({
                let (events, feed) = AsyncThrowingStream<ChatEvent, Error>.makeStream()
                feed.onTermination = { _ in request.ended.withLock { $0 += 1 } }
                request.feeds.append(feed)
                return events
            }) { request.saved.append($0) }
            return request
        }
        func count(_ request: Request) -> Int { request.ended.withLock { $0 } }

        let thread = ask(.annotation(documentID: document.id, id: removed.id)), other = ask(.annotation(documentID: document.id, id: kept.id))
        model.deleteAnnotation(removed.id, from: document.id)
        #expect(await eventually { count(thread) == 1 })
        #expect(count(other) == 0)

        let tutor = ask(.tutor(document.id))
        model.setTutorSession(nil, for: document.id)
        #expect(await eventually { count(tutor) == 1 })

        let chat = ask(.document(document.id)), folder = ask(.project(project.id))
        model.deleteDocument(document.id)
        #expect(await eventually { count(chat) == 1 && count(other) == 1 })
        #expect(count(folder) == 0)
        model.deleteProject(project.id)
        #expect(await eventually { count(folder) == 1 })
        let saved = ended.values.flatMap(\.saved)
        #expect(saved.isEmpty)
    }

    @Test func stopAllSavesPartialAnswers() async {
        let conversations = Conversations()
        var saved: [String] = []
        let (events, feed) = AsyncThrowingStream<ChatEvent, Error>.makeStream()
        conversations[.project(nil)].reply.start({ events }) { saved.append($0.content) }
        feed.yield(.text("So far"))
        #expect(await eventually { conversations[.project(nil)].reply.state == .streaming })
        conversations.stopAll()
        #expect(saved == ["So far"])
    }
}
