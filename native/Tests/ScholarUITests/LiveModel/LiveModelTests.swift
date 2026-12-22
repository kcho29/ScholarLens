import AppKit
import Foundation
import PDFKit
import Testing
@testable import ScholarCore
@testable import ScholarUI

/// Asks a real model everything the app can ask, over two invented papers. Slow and uses gigabytes of memory, so it
/// only runs when asked:
///
///     SCHOLARLENS_HOME=$(mktemp -d) SCHOLARLENS_LIVE_MODEL=/path/to/model.gguf \
///         swift test --filter LiveModelTests --no-parallel
///
/// `download` as the model fetches a 0.7 GB one. `SCHOLARLENS_LIVE_REPEATS` asks each question more than once. The
/// tests check what must hold for any model. Whether the answers are any good is for a person to read, in
/// `$SCHOLARLENS_HOME/transcript.md`.
@Suite(.serialized, .enabled(if: Live.isOn))
@MainActor struct LiveModelTests {
    // MARK: Marginalia

    @Test func marginalia() async throws {
        let lab = try await LiveLab()
        let session = try await lab.open()
        let editor = lab.app.marginalia.editor(for: session)
        let threads: [(String, SelectionAction, String, Int, String?)] = [
            ("define anchor, p. 2", .define, "anchor", 2, "The store holds anchors. An "),
            ("define anchor, p. 5", .define, "anchor", 5, "gave every rater the same five anchors before each session. An "),
            ("explain the gate, p. 3", .explain(nil), "The amplitude, the phase and the bias are learned separately for each layer.", 3, nil),
            ("explain with a question, p. 3", .explain("What happens to the reader if λ is zero?"), "The penalty weight is λ = 0.03.", 3, nil),
            ("ask ahead, p. 3", .explain("Does learning the gate turn out to matter in the end?"), "learned separately for each layer", 3, nil),
            ("cross-reference frozen gates, p. 6", .crossReference, "frozen gate", 6, nil),
            ("cross-reference anchor, p. 2", .crossReference, "anchor", 2, "The store holds anchors. An "),
        ]
        for run in 1...Live.repeats {
            for (title, action, text, page, before) in threads {
                let thread = try #require(editor.perform(action, on: TextSelection(text: text, page: page, before: before)))
                let reply = lab.app.marginalia.conversation(thread.id, in: lab.documents[0].id).reply
                if !reply.isActive { lab.app.marginalia.askFirstQuestion(of: thread.id, in: lab.documents[0].id) }
                let answer = try await lab.finish(reply, "Marginalia \(run): \(title)")
                #expect(reply.state == .finished)
                Live.log("links: \(lab.links(answer, pageCount: session.pageCount).map { "\($0.text)→\($0.page)" })")
                if page < 6 {
                    let request = try #require(lab.chat.calls.last?.request)
                    #expect(!request.context.contains("71.2"), "The surprise must not be sent")
                    #expect(!answer.contains("71.2"))
                }
            }
        }
        await lab.close()
    }

    // MARK: Document chat

    /// What a question needs, and one of the words that a right answer has. The best page is late for most of them.
    static let questions: [(question: String, page: Int, facts: [String])] = [
        ("How much energy did training use?", 7, ["4.1"]),
        ("How well does the frozen random gate do compared with the learned gate?", 6, ["71.2"]),
        ("What went wrong with characters who share a surname?", 7, ["17"]),
        ("What did raters dislike about the answers?", 5, ["chapter", "old-fashioned"]),
        ("What happened on technical manuals?", 7, ["4.2"]),
        ("Which component causes the largest loss when it is removed?", 6, ["8.7", "62.7", "averag"]),
        ("Who wrote this paper?", 1, ["Varga"]),
        ("What is the period of the gate, and how was it chosen?", 3, ["2,048", "2048"]),
    ]

    /// Each question opens a new chat.
    @Test(arguments: [false, true]) func firstQuestions(isDense: Bool) async throws {
        let lab = try await LiveLab(papers: [isDense ? .dense : .tidal])
        let session = try await lab.open()
        let chat = DocumentChat.of(lab.documents[0].id, in: lab.app)
        var right = 0, asked = 0
        for run in 1...Live.repeats {
            for (question, sparsePage, facts) in Self.questions {
                let page = isDense ? min((sparsePage + 1) / 2, 4) : sparsePage
                chat.clear()
                chat.ask(question, in: session)
                let answer = try await lab.finish(chat.conversation.reply, "First question\(isDense ? ", two columns" : "") \(run): \(question)")
                let isRight = facts.contains { answer.contains($0) }
                let sent = lab.chat.calls.last?.request?.context ?? ""
                asked += 1
                if isRight { right += 1 }
                Live.log("\(isRight ? "RIGHT" : "WRONG") | page \(page) sent: \(sent.contains("[Page \(page)]")) | page 1 sent: \(sent.contains("[Page 1]")) | \(sent.utf16.count) units | links \(lab.links(answer, pageCount: session.pageCount).map { "\($0.text)→\($0.page)" })")
            }
        }
        Live.log("\nFIRST QUESTIONS\(isDense ? ", two columns" : ""): \(right) of \(asked) right")
        await lab.close()
    }

    @Test func aConversation() async throws {
        let lab = try await LiveLab()
        let session = try await lab.open()
        let chat = DocumentChat.of(lab.documents[0].id, in: lab.app)
        for (question, _, facts) in Self.questions {
            chat.ask(question, in: session)
            let answer = try await lab.finish(chat.conversation.reply, "Conversation: \(question)")
            #expect(chat.conversation.reply.state == .finished)
            Live.log("\(facts.contains { answer.contains($0) } ? "RIGHT" : "WRONG") | links \(lab.links(answer, pageCount: session.pageCount).map { "\($0.text)→\($0.page)" })")
        }
        let human = try #require(session.sections.firstIndex { $0.title.hasSuffix("Human Evaluation") })
        chat.choose([human], in: session)
        for question in ["What is an anchor here?", "What accuracy does the tidal reader reach on LongShelf according to these pages?"] {
            chat.ask(question, in: session)
            try await lab.finish(chat.conversation.reply, "Section 5 only: \(question)")
            #expect(lab.chat.calls.last?.request?.context.contains("[Page 2]") == false)
        }
        await lab.close()
    }

    // MARK: Project chat

    @Test func projectChat() async throws {
        let lab = try await LiveLab()
        try await lab.open(page: 8)
        let chat = ProjectChat.of(lab.project.id, in: lab.app)
        let questions = [
            "Do the two papers agree on whether a gate must be learned? Cite the pages.",
            "Which paper uses the word anchor for what? Give the page for each.",
            "What period does each paper use for its gate? Cite the pages.",
            "Which paper asked people to judge the answers, and what did they find? Cite the page.",
            "When should I learn the gate and when should I freeze it? Cite pages from both papers.",
        ]

        for run in 1...Live.repeats {
            for question in questions {
                chat.clear()
                chat.ask(question)
                let answer = try await lab.finish(chat.conversation.reply, "Project \(run): \(question)")
                await chat.updateLinks()
                Live.log("links: \(lab.links(answer, documents: chat.links).map { "\($0.text)→\($0.page) of \($0.document ?? "?")" })")
            }
        }
        chat.ask("And which of them reports how much electricity it used?")
        try await lab.finish(chat.conversation.reply, "Project: follow-up")
        await lab.close()
    }

    // MARK: Tutor

    @Test(arguments: [true, false]) func tutor(answersWell: Bool) async throws {
        let lab = try await LiveLab()
        let session = try await lab.open()
        for depth in [TutorDepth.recall, .comprehension] {
            session.tutorSetup.scope = "Pages 2-5"
            session.tutorSetup.depth = depth
            let driver = TutorDriver(model: lab.app, documentID: lab.documents[0].id, pageCount: session.pageCount)
            driver.start(try session.tutorSetup.makeSession(text: try #require(session.text), sections: session.sections))
            let title = "Tutor, \(depth.rawValue), \(answersWell ? "good" : "bad") answers"
            var answers = 0, trail: [String] = []
            let bad = ["I don't know.", "It reads the whole book again at every token.", "No idea, sorry.", "I think the model averages everything it has seen."]
            while driver.session?.isUnderWay == true, answers < 30 {
                try await lab.finish(driver.conversation.reply, "\(title): \(driver.session?.phase.rawValue ?? "") \(driver.session?.currentChunk ?? 0), after \(answers) answers")
                guard let tutor = driver.session, tutor.isUnderWay else { break }
                if case .failed = driver.conversation.reply.state { Issue.record("The tutor failed"); break }
                Live.log("\n<details>\(tutor.messages.last { $0.role == .assistant }?.raw ?? "")</details>")
                trail.append("\(tutor.phase == .diagnostic ? "D" : "S\(tutor.currentChunk + 1)")")
                // A reader who has had enough of a section.
                if tutor.canSkipSection, trail.suffix(8).count == 8, Set(trail.suffix(8)).count == 1 {
                    trail.append("skipped")
                    driver.skipSection()
                    continue
                }
                let question = tutor.messages.last?.content ?? ""
                let answer = answersWell ? try await student(lab, question, tutor) : bad[answers % bad.count]
                Live.log("\n> STUDENT: \(answer)")
                driver.answer(answer, documentText: session.text)
                answers += 1
            }
            Live.log("\nTUTOR RESULT \(title): completed \(driver.session?.isCompleted ?? false), chunks \(driver.session?.chunks.count ?? 0), answers \(answers), trail \(trail.joined(separator: " "))")
            #expect(driver.session?.phase != .diagnostic, "Stuck in the diagnostic")
            driver.end()
        }
        await lab.close()
    }

    /// The model plays the reader too, with the text in front of it.
    private func student(_ lab: LiveLab, _ question: String, _ tutor: TutorSession) async throws -> String {
        let text = tutor.chunks.joined(separator: "\n\n")
        let request = ChatRequest(
            messages: [ChatMessage(role: .user, content: "Answer my teacher's question correctly and completely, in two to four sentences, in the first person. Answer every part. Write only the answer.\n\nQuestion: \(question)")],
            context: text
        )
        var answer = ""
        for try await piece in lab.chat.stream(request, settings: lab.app.settings) { answer += piece }
        return answer
    }

    // MARK: Limits and interruptions

    @Test func stopAndALongAnswer() async throws {
        let lab = try await LiveLab()
        let session = try await lab.open()
        let chat = DocumentChat.of(lab.documents[0].id, in: lab.app), reply = chat.conversation.reply
        chat.ask("Write a very long and detailed retelling of the whole paper, at least 6,000 words, section by section.", in: session)
        try await lab.until { reply.text.count > 200 }
        let clock = ContinuousClock(), stopped = clock.now
        reply.stop()
        #expect(reply.state == .stopped)
        // Nothing keeps running behind the reader's back.
        chat.ask("In one sentence, what is the store?", in: session)
        try await lab.finish(reply, "After Stop, \(clock.now - stopped) in")
        #expect(reply.state == .finished)
        chat.ask("Write a very long and detailed retelling of the whole paper, at least 6,000 words, section by section. Do not stop early.", in: session)
        let answer = try await lab.finish(reply, "A long answer")
        Live.log("characters \(answer.count), cut off \(reply.isCutOff)")
        await lab.close()
    }

    /// A small context, as on a Mac with little memory, and a chat that outgrows it.
    @Test func aChatThatOutgrowsTheContext() async throws {
        let lab = try await LiveLab { $0.memory = MemoryBudget(physicalBytes: 8 << 30, gpuBytes: 1 << 30) }
        let session = try await lab.open()
        let chat = DocumentChat.of(lab.documents[0].id, in: lab.app)
        for index in 0..<14 {
            chat.ask(index % 2 == 0 ? Self.questions[index / 2 % Self.questions.count].question + " Explain in about 400 words." : "Say more about that, in about 400 words.", in: session)
            try await lab.finish(chat.conversation.reply, "Small context, question \(index + 1)")
            #expect(chat.conversation.reply.state == .finished, "Question \(index + 1)")
        }
        await lab.close()
    }

    /// What opening the document saves the first question, by asking it from cold and with the engine already started.
    @Test func openingADocumentWarmsTheEngine() async throws {
        for isWarm in [false, true] {
            let lab = try await LiveLab()
            let clock = ContinuousClock(), opened = clock.now
            let session = try await lab.open()
            try await lab.until { if case .running = lab.app.modelManager.engine { true } else { false } }
            Live.log("\nReady \(clock.now - opened) after opening")
            // Opening is what starts it, so cold means stopping it again.
            if !isWarm { await lab.engine.stop() }
            let chat = DocumentChat.of(lab.documents[0].id, in: lab.app)
            chat.ask("In one sentence, what is tidal attention?", in: session)
            try await lab.finish(chat.conversation.reply, isWarm ? "Warm" : "Cold")
            #expect(chat.conversation.reply.state == .finished)
            await lab.close()
        }
    }

    @Test func unloadsWhenIdleAndComesBack() async throws {
        let lab = try await LiveLab { $0.idleTimeout = .seconds(3); $0.idleCheckInterval = .seconds(1) }
        let session = try await lab.open()
        let chat = DocumentChat.of(lab.documents[0].id, in: lab.app)
        for round in 1...2 {
            chat.ask("In one sentence, what is tidal attention?", in: session)
            try await lab.finish(chat.conversation.reply, "Before and after an idle stop \(round)")
            #expect(chat.conversation.reply.state == .finished)
            try await lab.until(timeout: .seconds(30)) { lab.app.modelManager.engine == .stopped }
        }
        await lab.close()
    }

    @Test(.enabled(if: Live.secondModel != nil)) func switchingModels() async throws {
        let lab = try await LiveLab()
        let session = try await lab.open()
        let second = try await LiveLab.path(of: Live.secondModel ?? "", in: lab.engine)
        let chat = DocumentChat.of(lab.documents[0].id, in: lab.app)
        for path in [lab.modelPath, second, lab.modelPath] {
            lab.app.updateSettings { $0.builtInModelPath = path }
            chat.ask("In one sentence: which benchmark does the paper use, and what did we talk about before?", in: session)
            try await lab.finish(chat.conversation.reply, "Switched to \(URL(filePath: path).lastPathComponent)")
            #expect(chat.conversation.reply.state == .finished)
        }
        await lab.close()
    }

    /// A thread and a chat at once share the server.
    @Test func twoAnswersAtOnce() async throws {
        let lab = try await LiveLab()
        let session = try await lab.open()
        let chat = DocumentChat.of(lab.documents[0].id, in: lab.app)
        let editor = lab.app.marginalia.editor(for: session)
        chat.ask("Summarise the results in about 300 words.", in: session)
        let thread = try #require(editor.perform(.explain(nil), on: TextSelection(text: "When a layer reads, its hidden state forms a query over all anchors", page: 2)))
        let reply = lab.app.marginalia.conversation(thread.id, in: lab.documents[0].id).reply
        if !reply.isActive { lab.app.marginalia.askFirstQuestion(of: thread.id, in: lab.documents[0].id) }
        try await lab.finish(chat.conversation.reply, "Two at once: the chat")
        try await lab.finish(reply, "Two at once: the thread")
        #expect(chat.conversation.reply.state == .finished && reply.state == .finished)
        await lab.close()
    }

    /// A scan: no text, only a picture of the page.
    @Test func aPicture() async throws {
        let lab = try await LiveLab(papers: [])
        let page = NSImage(size: .init(width: 900, height: 600), flipped: false) { rect in
            NSColor.white.setFill(); rect.fill()
            NSColor.systemRed.setFill(); NSRect(x: 100, y: 100, width: 150, height: 150).fill()
            NSColor.systemBlue.setFill(); NSRect(x: 400, y: 100, width: 150, height: 350).fill()
            ("Rainfall in May and June" as NSString).draw(at: .init(x: 100, y: 500), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 44), .foregroundColor: NSColor.black])
            ("May" as NSString).draw(at: .init(x: 130, y: 40), withAttributes: [.font: NSFont.systemFont(ofSize: 36), .foregroundColor: NSColor.black])
            ("June" as NSString).draw(at: .init(x: 430, y: 40), withAttributes: [.font: NSFont.systemFont(ofSize: 36), .foregroundColor: NSColor.black])
            return true
        }
        let tiff = try #require(page.tiffRepresentation), bitmap = try #require(NSBitmapImageRep(data: tiff))
        let png = try #require(bitmap.representation(using: .png, properties: [:]))
        let scan = PDFDocument()
        scan.insert(try #require(PDFPage(image: page)), at: 0)
        await lab.add("Scan.pdf", try #require(scan.dataRepresentation()), .pdf)
        let session = try await lab.open()
        #expect(session.text?.hasText == false)
        session.renderCurrentPage = { png }
        let chat = DocumentChat.of(lab.documents[0].id, in: lab.app)
        for question in ["What is the title of this chart?", "Which month has the taller bar, and what colour is it?"] {
            chat.ask(question, in: session)
            try await lab.finish(chat.conversation.reply, "Picture: \(question)")
            #expect(chat.conversation.reply.state == .finished)
        }
        await lab.close()
    }
}
