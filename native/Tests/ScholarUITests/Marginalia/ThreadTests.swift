import ScholarCore
import SwiftUI
import Testing
@testable import ScholarUI

@MainActor @Suite struct MarginaliaThreadTests {
    @Test func firstQuestionsAreTheWebApps() {
        func question(_ action: AssistantAction, _ prompt: String? = nil) -> String? {
            MarginaliaThreads.firstQuestion(for: Annotation(kind: .assistant(action), page: 1, text: "X", prompt: prompt))
        }
        #expect(question(.define) == #"Define "X". Provide a general definition drawing on broad academic knowledge, then explain how it is used in this specific context."#)
        #expect(question(.explain) == "Briefly explain this highlighted passage: \"X\"\n\nKeep your explanation concise and focused on just what is highlighted. Use the surrounding document context only as background reference.")
        #expect(question(.explain, "simply") == "Briefly explain this highlighted passage: \"X\"\n\nFocus: simply")
        #expect(question(.crossReference) == #"How is "X" used or defined in other papers in this project?"#)
        #expect(MarginaliaThreads.firstQuestion(for: Annotation(kind: .highlight, page: 1, text: "X")) == nil)
    }

    @Test(arguments: [RailTab?.none, .tutor, .marginalia]) func aNewThreadAsksOnceWhereverTheRailIs(tab: RailTab?) async {
        let test = await Marginalia()
        var rail = tab.map { tab in test.session.railTab = tab; return test.rail() }
        let id = test.create()
        #expect(await test.requests(1))
        await rail?.settle()
        rail = test.rail()
        await rail?.settle()
        test.session.activeAnnotationID = nil
        await rail?.settle()
        test.session.activeAnnotationID = id
        await rail?.settle()
        await test.pause()
        #expect(test.chat.calls.count == 1 && test.texts(id).count == 1)

        test.chat.calls[0].feed.yield(.text("A place."))
        test.chat.calls[0].feed.finish()
        #expect(await eventually { test.texts(id).last == "A place." })
        #expect(test.thread(id)?.messages.map(\.role) == [.user, .assistant])
    }

    @Test func aRelaunchNeverAsksAgain() async {
        let test = await Marginalia()
        let answered = test.create(), cut = test.create(.explain(nil))
        #expect(await test.requests(2))
        let first = test.chat.calls.firstIndex { $0.question.hasPrefix("Define") }!
        test.chat.calls[first].feed.yield(.text("Done"))
        test.chat.calls[first].feed.finish()
        #expect(await eventually { test.texts(answered).count == 2 })
        test.app.conversations.stopAll()
        await test.app.flush()

        let again = await Marginalia(await test.store.load())
        #expect(again.texts(answered).count == 2 && again.texts(cut).count == 1)
        let rail = again.rail()
        for id in [answered, cut] {
            again.session.activeAnnotationID = id
            await rail.settle()
        }
        await again.pause()
        #expect(again.chat.calls.isEmpty)
        // The unanswered one can still be answered by hand.
        #expect(again.app.marginalia.answer(cut, in: "a"))
        #expect(await again.requests(1))
        #expect(again.texts(cut).count == 1 && again.chat.calls[0].request.messages.count == 1)
    }

    @Test func anImportedThreadWithoutMessagesAsksWhenOpened() async {
        let test = await Marginalia()
        test.app.setAnnotations([Annotation(id: "old", kind: .assistant(.explain), page: 1, text: "word")], for: "a")
        let rail = test.rail()
        await rail.settle()
        #expect(test.chat.calls.isEmpty)
        test.session.activeAnnotationID = "old"
        await rail.settle()
        #expect(await test.requests(1))
        await test.pause()
        #expect(test.chat.calls.count == 1)
    }

    @Test func twoThreadsAnswerAtOnce() async {
        let test = await Marginalia()
        let one = test.create(.define), two = test.create(.explain(nil))
        #expect(await test.requests(2))
        let define = test.chat.calls.first { $0.question.hasPrefix("Define") }!, explain = test.chat.calls.first { $0.question.hasPrefix("Briefly") }!
        explain.feed.yield(.text("second "))
        define.feed.yield(.text("first "))
        explain.feed.yield(.text("done"))
        define.feed.yield(.text("done"))
        define.feed.finish()
        #expect(await eventually { test.texts(one).last == "first done" })
        #expect(test.reply(two).isActive && test.texts(two).count == 1)
        explain.feed.finish()
        #expect(await eventually { test.texts(two).last == "second done" })
        #expect(test.texts(one).count == 2 && test.texts(two).count == 2)
    }

    @Test func deletingAThreadEndsItsAnswerForGood() async {
        let test = await Marginalia()
        let id = test.create()
        #expect(await test.requests(1))
        test.chat.calls[0].feed.yield(.text("Half"))
        #expect(await eventually { test.reply(id).state == .streaming })
        test.step { test.editor.delete(id) }
        #expect(test.session.activeAnnotationID == nil && test.thread(id) == nil)
        #expect(await eventually { test.chat.ended.contains(0) })
        test.chat.calls[0].feed.yield(.text(" late"))
        test.undo.undo()
        // Back with its question, which is not sent a second time by itself.
        let rail = test.rail()
        test.session.activeAnnotationID = id
        await rail.settle()
        await test.pause()
        #expect(test.texts(id).count == 1 && test.chat.calls.count == 1 && test.reply(id).state == .idle)
    }

    @Test func undoneAndRedoneCreationDoesNotAskTwice() async {
        let test = await Marginalia()
        let id = test.create()
        #expect(await test.requests(1))
        test.undo.undo()
        #expect(test.thread(id) == nil)
        test.undo.redo()
        #expect(test.thread(id) != nil)
        await test.pause()
        #expect(test.chat.calls.count == 1)
    }

    @Test(arguments: [true, false]) func anAnswerEndsInTheDocumentItStartedIn(closing: Bool) async {
        let test = await Marginalia()
        let id = test.create()
        #expect(await test.requests(1))
        test.chat.calls[0].feed.yield(.text("Part"))
        #expect(await eventually { test.reply(id).state == .streaming })
        if closing { test.app.closeReader() } else { test.open("b") }
        test.chat.calls[0].feed.yield(.text(" and rest"))
        test.chat.calls[0].feed.finish()
        #expect(await eventually { test.texts(id).last == "Part and rest" })
        #expect(test.app.annotations(for: "b").isEmpty)
    }

    @Test func anAnswerJoinsWhatIsThereWhenItEnds() async {
        let test = await Marginalia()
        let id = test.create(), other = test.create(.highlight(.blue))
        #expect(await test.requests(1))
        let extra = ChatMessage(role: .user, content: "added meanwhile")
        test.app.updateAnnotation(id, in: "a") { $0.messages.append(extra); $0.note = "kept" }
        test.app.deleteAnnotation(other, from: "a")
        test.chat.calls[0].feed.yield(.text("Answer"))
        test.chat.calls[0].feed.finish()
        #expect(await eventually { test.texts(id).count == 3 })
        #expect(test.texts(id).suffix(2) == ["added meanwhile", "Answer"] && test.thread(id)?.note == "kept" && test.thread(other) == nil)
    }

    @Test func failuresAreShownNotSavedAndRetried() async {
        let test = await Marginalia()
        let id = test.create()
        #expect(await test.requests(1))
        test.chat.calls[0].feed.yield(.text("Par"))
        test.chat.calls[0].feed.finish(throwing: FakeError("No server."))
        #expect(await eventually { test.reply(id).state == .failed("No server.") })
        #expect(test.texts(id).count == 1)
        test.reply(id).retry()
        #expect(await test.requests(2))
        #expect(test.chat.calls[1].request.messages == test.thread(id)?.messages)
        test.chat.calls[1].feed.yield(.text("Whole"))
        test.chat.calls[1].feed.finish()
        #expect(await eventually { test.texts(id).last == "Whole" })
        #expect(test.texts(id).count == 2)
    }

    @Test func followUpsSendTheWholeThread() async {
        let test = await Marginalia()
        let id = test.create()
        for turn in 0..<3 {
            #expect(await test.requests(turn + 1))
            #expect(!test.app.marginalia.ask("too early", in: id, of: "a"))
            test.chat.calls[turn].feed.yield(.text("answer \(turn)"))
            test.chat.calls[turn].feed.finish()
            #expect(await eventually { test.texts(id).count == turn * 2 + 2 })
            #expect(test.app.marginalia.ask("question \(turn + 1)", in: id, of: "a"))
        }
        #expect(await test.requests(4))
        let sent = test.chat.calls[3].request
        #expect(sent.messages.dropFirst().map(\.content) == ["answer 0", "question 1", "answer 1", "question 2", "answer 2", "question 3"])
        #expect(sent.guidance == .definition(page: 2, of: 10))
        #expect(sent.context == test.chat.calls[0].request.context)
    }

    @Test func answeringAgainReplacesOnlyTheLastAnswer() async throws {
        let test = await Marginalia()
        let id = test.create()
        #expect(await test.requests(1))
        test.chat.calls[0].feed.yield(.text("one"))
        test.chat.calls[0].feed.finish()
        #expect(await eventually { test.texts(id).count == 2 })
        let answer = try #require(test.thread(id)?.messages.last)
        test.app.marginalia.answerAgain(answer, in: id, of: "a")
        test.app.marginalia.answerAgain(answer, in: id, of: "a")
        #expect(await test.requests(2))
        test.chat.calls[1].feed.yield(.text("two"))
        test.chat.calls[1].feed.finish()
        #expect(await eventually { test.texts(id).last == "two" })
        #expect(test.texts(id).count == 2 && test.chat.calls.count == 2)

        test.app.marginalia.answerAgain(try #require(test.thread(id)?.messages.last), in: id, of: "a")
        #expect(await test.requests(3))
        test.chat.calls[2].feed.finish(throwing: ChatError.offline)
        #expect(await eventually { test.texts(id).last == "two" && test.app.errorMessage?.contains("kept") == true })
    }

    /// A passage in Chinese can fill a small model with a single question.
    @Test func aThreadThatDoesNotFitGetsLessText() {
        let text = DocumentText(pages: [.init(number: 1, text: String(repeating: "字", count: 9000) + "。注意力")])
        func size(_ limit: Int) -> Int { ContextBuilder.spoilerSafeContext(text, selection: "注意力", page: 1, limit: limit).count }
        #expect(size(1000) < size(4000) / 2)
    }

    // MARK: What is sent

    @Test func nothingAfterTheSelectionIsSent() async {
        var settings = AppSettings()
        settings.provider = .endpoint
        settings.spoilerGuardInProjectChat = false
        let test = await Marginalia(settings: settings)
        test.create(.explain(nil), "bank\nof", before: "First bank of the river. Then ")
        test.create(.explain(nil), "passage not in the text")
        #expect(await test.requests(2))
        let found = test.chat.calls.first { $0.question.contains("bank") }!.request, missing = test.chat.calls.first { $0.question.contains("passage not") }!.request
        #expect(found.context == "Selected text: \"bank\nof\"\n\n[Page 1]\nAttention is a word. We begin.\n\n[Page 2]\nFirst bank of the river. Then bank of")
        #expect(missing.context == "Selected text: \"passage not in the text\"\n\n[Page 1]\nAttention is a word. We begin.")
        #expect(found.guidance == .guarded(page: 2, of: 10))
    }

    @Test func aQuestionWaitsForTheText() async {
        let gate = Gate(open: false)
        let test = await Marginalia(gate: gate)
        let id = test.create()
        await test.pause()
        #expect(test.chat.calls.isEmpty && test.reply(id).state == .waiting)
        await gate.open()
        #expect(await test.requests(1))
        #expect(test.chat.calls[0].request.context.contains("[Page 1]"))
    }

    @Test func aDocumentWithoutTextSendsOnlyThePassage() async {
        let test = await Marginalia()
        test.open("d")
        test.create(.define, "scan")
        #expect(await test.requests(1))
        #expect(test.chat.calls[0].request.context == "Selected text: \"scan\"")
    }

    @Test func crossReferencesBringExcerptsFromTheFolder() async {
        let test = await Marginalia()
        test.create(.crossReference, "bank of money", before: "First bank of the river. Then ")
        #expect(await test.requests(1))
        let context = test.chat.calls[0].request.context
        #expect(context.contains("[Source 1: Other.pdf, Page 2]\nThe bank of money is defined as a lender."))
        #expect(!context.contains("SECRET") && !context.contains("another folder"))
        test.open("c")
        test.create(.crossReference, "bank", page: 1)
        #expect(await test.requests(2))
        #expect(test.chat.calls[1].request.context.contains("There are no other documents in this folder."))
    }

    // MARK: Without a model

    @Test func aQuestionWaitsForTheAssistantToBeSetUp() async {
        let test = await Marginalia(settings: AppSettings())
        let id = test.create()
        #expect(await eventually { test.app.modelManager.readiness == .needsSetup })
        await test.pause()
        #expect(test.chat.calls.isEmpty && test.texts(id).count == 1)
        test.app.updateSettings { $0.provider = .endpoint }
        #expect(await test.requests(1))
        await test.pause()
        #expect(test.chat.calls.count == 1)
    }

    @Test func aDeletedThreadStopsWaitingForTheAssistant() async {
        let test = await Marginalia(settings: AppSettings())
        let id = test.create()
        #expect(await eventually { test.app.modelManager.readiness == .needsSetup })
        test.step { test.editor.delete(id) }
        test.app.updateSettings { $0.provider = .endpoint }
        await test.pause()
        #expect(test.chat.calls.isEmpty)
    }
}
