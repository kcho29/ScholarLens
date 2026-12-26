import Foundation
@testable import ScholarCore
import Testing
@testable import ScholarUI

private typealias Step = ScriptedTutor.Step
private let diagnostic = Step.raw(tagged("What do you know about attention?"))
private let assessed = Step.raw(tagged("Good start.", evaluation: "Knows RNNs.", "DIAGNOSTIC_COMPLETE"))
private func question(_ text: String, _ evaluation: String = "") -> Step { .raw(tagged(text, evaluation: evaluation)) }
private func mastered(_ text: String = "Well done.") -> Step { .raw(tagged(text, evaluation: "all tested", "CHUNK_MASTERED")) }

@MainActor @Suite struct TutorSessions {
    /// 1,600 words make three sections.
    @Test func wholeSession() async throws {
        let tutor = await TutorFixture([diagnostic, assessed, question("Q1"), question("Q1b", "tested a"), mastered(), question("Q2"), mastered(), question("Q3"), mastered("The end.")])
        tutor.reader.tutorSetup.goal = "  exam "
        try tutor.start()
        await tutor.settled()
        #expect(tutor.session?.scope == "Pages 1-10" && tutor.session?.chunks.count == 3)
        #expect(tutor.session?.phase == .diagnostic && tutor.visible == ["What do you know about attention?"])
        #expect(tutor.chat.requests[0].context.contains("p1x0 ") && tutor.chat.requests[0].context.contains("\"exam\""))

        await tutor.reply("Some")
        #expect(tutor.session?.phase == .evaluating && tutor.session?.baselineKnowledge == "Knows RNNs.")
        #expect(tutor.visible.last == "Q1")
        #expect(tutor.chat.requests[2].context.contains("Knows RNNs.") && tutor.chat.requests[2].context.contains(tutor.session!.chunks[0]))
        #expect(tutor.chat.requests[2].messages.map(\.content) == ["Begin the quiz session. Ask your first question."])

        await tutor.reply("A1")
        #expect(tutor.session?.evaluationState == "tested a" && tutor.session?.currentChunk == 0)
        // Earlier replies go back with their tags.
        #expect(tutor.chat.requests[3].messages.contains { $0.content.contains("<response>Q1</response>") })
        await tutor.reply("A1b")
        #expect(tutor.chat.requests[4].context.contains("tested a"))
        #expect(tutor.session?.currentChunk == 1 && tutor.session?.evaluationState == "")
        #expect(tutor.chat.requests[5].context.contains(tutor.session!.chunks[1]) && !tutor.chat.requests[5].context.contains("tested a"))
        #expect(tutor.chat.requests[5].messages.map(\.content) == ["I am ready for the next section. Ask your first question."])

        await tutor.reply("A2")
        #expect(tutor.session?.currentChunk == 2)
        await tutor.reply("A3")
        #expect(tutor.session?.isCompleted == true && tutor.session?.isActive == false && tutor.session?.currentChunk == 3)
        #expect(tutor.visible.last == "The end." && tutor.chat.requests.count == 9)
        #expect(!tutor.visible.contains { $0.contains("<") || $0.contains("Session started") || $0.contains("Let's begin") || $0.contains("I am ready") })

        await tutor.reply("More")
        #expect(tutor.chat.requests.count == 9, "a completed session takes no answers")
        #expect(await tutor.relaunch().session == tutor.session)
    }

    @Test func oneSection() async throws {
        let tutor = await TutorFixture([diagnostic, assessed, question("Q1"), mastered()], text: TutorFixture.text(pages: 1, wordsPerPage: 40))
        try tutor.start()
        await tutor.settled()
        await tutor.reply("a")
        await tutor.reply("b")
        #expect(tutor.session?.isCompleted == true && tutor.session?.chunks.count == 1 && tutor.session?.scope == "Page 1")
    }

    /// Where a turn can be interrupted: what has been played, what is said, and the turn then due.
    enum Point: CaseIterable, Sendable { case opening, diagnosticAnswer, firstQuestion, answer, nextQuestion, lastAnswer }

    /// Takes a new session to the moment the interrupted turn begins, with `steps` from that turn on.
    private func reach(_ point: Point, _ steps: [Step]) async throws -> TutorFixture {
        let script: [Step], answers: Int
        switch point {
        case .opening: (script, answers) = ([], 0)
        case .diagnosticAnswer: (script, answers) = ([diagnostic], 1)
        case .firstQuestion: (script, answers) = ([diagnostic, assessed], 1)
        case .answer: (script, answers) = ([diagnostic, assessed, question("Q1")], 2)
        case .nextQuestion: (script, answers) = ([diagnostic, assessed, question("Q1"), mastered()], 2)
        case .lastAnswer: (script, answers) = ([diagnostic, assessed, question("Q1"), mastered(), question("Q2")], 3)
        }
        let tutor = await TutorFixture(script + steps, text: TutorFixture.text(pages: 1, wordsPerPage: 1000))
        try tutor.start()
        for index in 0..<answers {
            await tutor.settled()
            tutor.driver.answer("answer \(index)")
        }
        #expect(await eventuallyTrue { tutor.chat.requests.count > script.count })
        return tutor
    }

    private func result(_ point: Point) -> [Step] {
        switch point {
        case .opening: [diagnostic]
        case .diagnosticAnswer: [question("Tell me more")]
        case .firstQuestion, .nextQuestion: [question("Question")]
        case .answer: [mastered(), question("Q2")]
        case .lastAnswer: [mastered()]
        }
    }

    /// The session after the interrupted turn is made good, compared with one never interrupted.
    private func expectSame(_ tutor: TutorFixture, as point: Point) async throws {
        let smooth = try await reach(point, result(point))
        await smooth.settled()
        await tutor.settled()
        let (a, b) = (try #require(tutor.session), try #require(smooth.session))
        #expect(a.phase == b.phase && a.currentChunk == b.currentChunk && a.evaluationState == b.evaluationState)
        #expect(a.baselineKnowledge == b.baselineKnowledge && a.isActive == b.isActive)
        #expect(a.messages.map(\.content) == b.messages.map(\.content))
        #expect(a.messages.map(\.raw) == b.messages.map(\.raw))
    }

    @Test(arguments: Point.allCases) func failureThenRetry(_ point: Point) async throws {
        let tutor = try await reach(point, [.fail("Server down.", after: "<evaluation>x</evaluation><response>Half")])
        await tutor.settled()
        #expect(tutor.state == .failed("Server down."))
        #expect(!tutor.visible.contains { $0.contains("Half") || $0.contains("Server") })
        let before = tutor.session
        tutor.chat.then(.fail("Still down."))
        tutor.driver.conversation.reply.retry()
        await tutor.settled()
        #expect(tutor.session == before, "a failed retry changes nothing")
        #expect(tutor.chat.sessions.last == tutor.chat.sessions.dropLast().last, "a retry asks the same thing")
        tutor.chat.then(result(point))
        tutor.driver.conversation.reply.retry()
        await tutor.settled()
        try await expectSame(tutor, as: point)
    }

    @Test(arguments: Point.allCases) func stopThenContinue(_ point: Point) async throws {
        let tutor = try await reach(point, [.hang("<evaluation>x</evaluation><response>Half a")])
        #expect(await tutor.streaming())
        let before = tutor.session
        tutor.driver.conversation.reply.stop()
        #expect(tutor.session == before && tutor.state == .stopped && tutor.session?.awaitsTutor == true)
        #expect(await eventuallyTrue { tutor.chat.cancelled == 1 })
        tutor.chat.then(result(point))
        tutor.driver.ask()
        await tutor.settled()
        try await expectSame(tutor, as: point)
    }

    @Test(arguments: Point.allCases) func quitThenContinue(_ point: Point) async throws {
        let tutor = try await reach(point, [.hang("<evaluation>x</evaluation><response>Half a")])
        #expect(await tutor.streaming())
        let later = await tutor.relaunch()
        #expect(later.session == tutor.session && later.session?.awaitsTutor == true)
        #expect(later.chat.requests.isEmpty, "nothing is asked until the reader says so")
        later.chat.then(result(point))
        later.driver.ask(documentText: later.reader.text)
        await later.settled()
        try await expectSame(later, as: point)
    }

    @Test func relaunchAtAQuestion() async throws {
        let tutor = await TutorFixture([diagnostic])
        try tutor.start()
        await tutor.settled()
        let later = await tutor.relaunch([assessed, question("Q1")])
        #expect(later.session == tutor.session && later.session?.awaitsTutor == false)
        await later.reply("I know RNNs")
        #expect(later.session?.phase == .evaluating && later.visible.last == "Q1")
        #expect(later.chat.requests[0].context == tutor.chat.requests[0].context, "the overview is saved with the session")
    }

    @Test func answeringAgainAfterAFailure() async throws {
        let tutor = await TutorFixture([diagnostic, .fail("Down.")])
        try tutor.start()
        await tutor.settled()
        await tutor.reply("One")
        tutor.chat.then(assessed, question("Q1"))
        await tutor.reply("Two")
        #expect(tutor.session?.phase == .evaluating)
        #expect(tutor.visible == ["What do you know about attention?", "One", "Two", "Good start.", "Q1"])
    }

    @Test func noAnswerBeforeTheQuestion() async throws {
        let tutor = await TutorFixture([diagnostic, assessed, .fail("Down.")])
        try tutor.start()
        await tutor.settled()
        await tutor.reply("One")
        #expect(tutor.session?.hasQuestion == false)
        await tutor.reply("Two")
        #expect(tutor.chat.requests.count == 3 && !tutor.visible.contains("Two"))
    }

    @Test(arguments: [
        "Plain question?",
        "<response>Plain question?",
        "<evaluation>secret</evaluation>Plain question?",
        "<evaluation>secret\n<response>Plain question?</response>",
        "<EVALUATION>secret</EVALUATION><Response>Plain question?</Response><status>MAYBE</status>",
        "<response>Plain question?</response><status>DIAGNOSTIC_COMPLETE</status>"
    ]) func malformedOutputKeepsTheSession(_ raw: String) async throws {
        let tutor = await TutorFixture([diagnostic, assessed, question("Q1"), question("Q1b", "tested a"), .raw(raw)])
        try tutor.start()
        await tutor.settled()
        for answer in ["a", "b", "c"] { await tutor.reply(answer) }
        #expect(tutor.visible.last == "Plain question?")
        #expect(tutor.session?.phase == .evaluating && tutor.session?.currentChunk == 0)
        #expect(tutor.session?.evaluationState == (raw.lowercased().contains("secret") ? "secret" : "tested a"))
        #expect(tutor.session?.messages.last?.raw == raw)
    }

    @Test(arguments: ["", "   ", "<evaluation>x</evaluation>", "<response></response><status>CONTINUE</status>"])
    func emptyOutputIsAFailure(_ raw: String) async throws {
        let tutor = await TutorFixture([diagnostic, .raw(raw)])
        try tutor.start()
        await tutor.settled()
        let count = tutor.session!.messages.count
        await tutor.reply("a")
        guard case .failed = tutor.state else { Issue.record("\(tutor.state)"); return }
        #expect(tutor.session?.messages.count == count + 1)
    }

    /// For models that never call a section mastered.
    @Test func theReaderCanLeaveASection() async throws {
        let stuck = Array(repeating: question("Q"), count: 4)
        let tutor = await TutorFixture([diagnostic, assessed] + stuck, text: TutorFixture.text(pages: 1, wordsPerPage: 1000))
        try tutor.start()
        await tutor.settled()
        for answer in ["a", "b", "c"] {
            #expect(tutor.session?.canSkipSection == false)
            await tutor.reply(answer)
        }
        tutor.driver.skipSection()
        #expect(tutor.session?.currentChunk == 0, "too early")
        await tutor.reply("d")
        #expect(tutor.session?.canSkipSection == true)
        tutor.chat.then(stuck)
        tutor.driver.skipSection()
        await tutor.settled()
        #expect(tutor.session?.currentChunk == 1 && tutor.session?.evaluationState == "" && tutor.session?.hasQuestion == true)
        #expect(tutor.chat.requests.last?.context.contains(tutor.session!.chunks[1]) == true)
        #expect(tutor.chat.requests.last?.messages.map(\.content) == ["I am ready for the next section. Ask your first question."])
        #expect(tutor.session?.canSkipSection == false && tutor.session?.skippedSections == 1)
        for answer in ["a", "b", "c"] { await tutor.reply(answer) }
        tutor.driver.skipSection()
        #expect(tutor.session?.isCompleted == true && tutor.session?.skippedSections == 2)
        #expect(!tutor.visible.contains { $0.contains("move on") })
    }

    @Test func skippedSectionsAreNotCountedAsMastered() {
        var session = TutorSession(phase: .evaluating, scope: "", depth: .recall, chunks: ["1", "2", "3"])
        session.receive(TutorReply(content: "Q", evaluationState: "", status: .chunkMastered), as: ChatMessage(role: .assistant, content: "Q"))
        #expect(session.masteryDescription == "1 of 3")
        for _ in 0..<3 { session.messages += [ChatMessage(role: .user, content: "a"), ChatMessage(role: .assistant, content: "Q")] }
        session.skipSection()
        #expect(session.currentChunk == 2 && session.masteredSections == 1 && session.masteryDescription == "1 of 3, 1 skipped")
    }

    @Test func advancingWithoutWords() async throws {
        let tutor = await TutorFixture([diagnostic, .raw("<status>DIAGNOSTIC_COMPLETE</status>"), question("Q1"), .raw("<status>chunk mastered</status>"), question("Q2")])
        try tutor.start()
        await tutor.settled()
        await tutor.reply("a")
        #expect(tutor.visible.last == "Q1")
        await tutor.reply("b")
        #expect(tutor.session?.currentChunk == 1 && tutor.visible.last == "Q2" && !tutor.visible.contains(""))
    }

    @Test func cutOffReplyIsKeptAndMarked() async throws {
        let tutor = await TutorFixture([.cutOff("<evaluation>x</evaluation><response>A long que")])
        try tutor.start()
        await tutor.settled()
        #expect(tutor.visible == ["A long que"] && tutor.driver.conversation.reply.isCutOff)
    }

    @Test func cancellationFromBelowIsNotAnError() async throws {
        let tutor = await TutorFixture([.cancelled])
        try tutor.start()
        await tutor.settled()
        #expect(tutor.state == .stopped && tutor.visible.isEmpty && tutor.session?.awaitsTutor == true)
    }

    @Test func endingForGood() async throws {
        let tutor = await TutorFixture([.hang("<response>Half")])
        try tutor.start()
        #expect(await tutor.streaming())
        tutor.driver.end()
        #expect(await eventuallyTrue { tutor.chat.cancelled == 1 })
        #expect(tutor.session == nil && tutor.state == .idle)
        tutor.chat.then(diagnostic)
        try tutor.start()
        await tutor.settled()
        #expect(tutor.visible == ["What do you know about attention?"])
        tutor.driver.end()
        await tutor.model.flush()
        #expect(await tutor.store.load().tutorSessions.isEmpty)
    }

    @Test func switchingDocumentsMidTurn() async throws {
        let tutor = await TutorFixture([diagnostic, assessed, .hang("<response>Half")])
        try tutor.start()
        await tutor.settled()
        tutor.driver.answer("a")
        tutor.model.open(tutor.other)
        #expect(await eventuallyTrue { tutor.chat.requests.count == 3 })
        #expect(await tutor.streaming(), "the first question arrives while another document shows")
        #expect(tutor.session?.phase == .evaluating && tutor.model.tutorSessions["other"] == nil)
        #expect(tutor.model.conversations[.tutor("other")].reply.state == .idle)
        #expect(tutor.reader.tutorSetup.scope.isEmpty)
    }

    @Test func deletingTheDocumentMidTurn() async throws {
        let tutor = await TutorFixture([.hang("<response>Half")])
        try tutor.start()
        #expect(await tutor.streaming())
        tutor.model.deleteDocument(tutor.document.id)
        #expect(await eventuallyTrue { tutor.chat.cancelled == 1 })
        await tutor.model.flush()
        #expect(tutor.session == nil)
        #expect(await tutor.store.load().tutorSessions.isEmpty)
    }

    @Test func oldWebSessionsGetWhatTheyLack() async throws {
        let tutor = await TutorFixture([question("Q")])
        tutor.model.setTutorSession(TutorSession(phase: .evaluating, scope: "Pages 2-3", depth: .recall, chunks: [], currentChunk: 0, messages: [
            ChatMessage(role: .assistant, content: "Old question")
        ]), for: tutor.document.id)
        await tutor.reply("a")
        #expect(tutor.session?.chunks.count == 1 && tutor.chat.requests[0].context.contains("p2x0 ") && !tutor.chat.requests[0].context.contains("p1x0 "))
        #expect(tutor.session?.scopeOutline.hasPrefix("p2x0 ") == true && tutor.session?.scopeOutline.hasSuffix("...") == true)
    }
}

@MainActor @Suite struct TutorSetups {
    private let text = TutorFixture.text(pages: 10, wordsPerPage: 160)
    private let sections = [
        DocumentSection(title: "Intro", startPage: 1, endPage: 2, level: 0),
        DocumentSection(title: "Method", startPage: 3, endPage: 6, level: 0),
        DocumentSection(title: "Results", startPage: 7, endPage: 7, level: 0)
    ]

    @Test func scopes() throws {
        let setup = TutorSetup()
        func scope(_ typed: String) throws -> String {
            setup.scope = typed
            return try setup.makeSession(text: text, sections: sections).scope
        }
        #expect(try scope("") == "Pages 1-10")
        #expect(try scope("pages 5 to 7") == "Pages 5-7")
        #expect(try scope("5–7") == "Pages 5-7")
        #expect(throws: PageScope.Problem.unreadable) { try scope("the introduction") }
        #expect(throws: PageScope.Problem.outside(last: 10)) { try scope("50-60") }
        setup.sections = [2, 0]
        #expect(try scope("5") == "Pages 1-2, 7", "ticked sections win, without the pages between them")
        setup.depth = .mastery
        setup.goal = "x"
        setup.reset()
        #expect(setup.scope.isEmpty && setup.sections.isEmpty && setup.depth == .comprehension && setup.goal.isEmpty)
    }

    @Test func blankPagesAreRefused() {
        let setup = TutorSetup()
        setup.scope = "2"
        let text = DocumentText(pages: [.init(number: 1, text: "words"), .init(number: 2, text: " \n")])
        #expect(throws: TutorSetup.NoText.self) { try setup.makeSession(text: text, sections: []) }
    }

    @Test(arguments: [(800, 1), (801, 2), (1600, 3)]) func sectionCount(words: Int, chunks: Int) throws {
        #expect(try TutorSetup().makeSession(text: TutorFixture.text(pages: 1, wordsPerPage: words), sections: []).chunks.count == chunks)
    }
}
