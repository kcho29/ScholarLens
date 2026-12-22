import AppKit
import ScholarCore
import SwiftUI
import Testing
@testable import ScholarUI

/// Draws every state. Pictures are written when SCHOLARLENS_SNAPSHOTS names a folder.
@MainActor @Suite(.serialized) struct TutorSnapshots {
    enum Scene: String, CaseIterable, Sendable {
        case setup, setupSections, setupArticle, setupLoading, setupNoText, setupFailed
        case waiting, diagnostic, streaming, evaluating, failed, stopped, mastered, completed, completedNoText, stuck, finished
    }

    private static let sections = [("Introduction", 1, 2, 0), ("Background and related work on sequence transduction models", 2, 3, 0), ("Model architecture", 3, 6, 0), ("Attention", 3, 5, 1), ("Results", 7, 9, 0), ("Conclusion", 10, 10, 0)]
        .map { DocumentSection(title: $0.0, startPage: $0.1, endPage: $0.2, level: $0.3) }

    private func fixture(_ scene: Scene) async throws -> TutorFixture {
        let ask = ScriptedTutor.Step.raw(tagged("What do you already know about **attention** in sequence models?"))
        let assessed = ScriptedTutor.Step.raw(tagged("Thanks, that helps me choose where to begin.", evaluation: "ok", "DIAGNOSTIC_COMPLETE"))
        let question = ScriptedTutor.Step.raw(tagged("Why does the model divide by $\\sqrt{d_k}$ before the softmax? See page 4."))
        let mastered = ScriptedTutor.Step.raw(tagged("Exactly right.", evaluation: "ok", "CHUNK_MASTERED"))
        let none = DocumentText(pages: [.init(number: 1, text: "")])
        var steps: [ScriptedTutor.Step] = [], answers = 0
        var text = TutorFixture.text(pages: 10, wordsPerPage: 160)
        switch scene {
        case .setup, .setupSections, .setupLoading, .setupFailed: break
        case .setupArticle: text = TutorFixture.text(pages: 1, wordsPerPage: 900)
        case .setupNoText, .completedNoText: text = none
        case .waiting: steps = [.hang("")]
        case .diagnostic: steps = [ask]
        case .streaming: (steps, answers) = ([ask, assessed, .hang("<response>Why does the model divide by $\\sqrt{d_k}$ bef")], 1)
        case .evaluating: (steps, answers) = ([ask, assessed, question], 1)
        case .failed: (steps, answers) = ([ask, .fail("Can’t connect to 127.0.0.1:1234. Make sure LM Studio, Ollama or your server is running.")], 1)
        case .stopped: (steps, answers) = ([ask, .hang("<response>Half")], 1)
        case .mastered: (steps, answers) = ([ask, assessed, question, mastered, question], 2)
        case .stuck, .finished: (steps, answers) = ([ask, assessed, question, question, question, question], 4)
        case .completed: (steps, answers) = ([ask, assessed, question, mastered, question, mastered, question, mastered], 4)
        }
        let tutor = await TutorFixture(steps, text: text, sections: [.setupArticle, .setup].contains(scene) ? [] : Self.sections, extractionError: scene == .setupFailed ? "The file is damaged." : nil)
        if scene == .setupSections { tutor.reader.tutorSetup.sections = [0, 3] }
        if scene == .completedNoText {
            tutor.model.setTutorSession(TutorSession(phase: .completed, isActive: false, scope: "Pages 1-10", depth: .recall, chunks: ["a"], currentChunk: 1, messages: [ChatMessage(role: .assistant, content: "Well done.")]), for: tutor.document.id)
        }
        guard !steps.isEmpty else { return tutor }
        try tutor.start()
        for index in 0..<answers where scene != .mastered || index < answers - 1 {
            await tutor.settled()
            tutor.driver.answer(index == 0 ? "A little. RNNs process tokens in order, and attention looks at all of them." : "Because large dot products push the softmax into regions with tiny gradients.")
        }
        if [.waiting, .streaming, .stopped].contains(scene) {
            #expect(await eventuallyTrue { tutor.chat.requests.count == steps.count })
            if scene != .waiting { #expect(await tutor.streaming()) }
            if scene == .stopped { tutor.driver.conversation.reply.stop() }
        } else { await tutor.settled() }
        if scene == .finished {
            // The last of the sections, left like the others.
            var session = try #require(tutor.session)
            session.chunks = [session.chunks[0]]
            tutor.model.setTutorSession(session, for: tutor.document.id)
            tutor.driver.skipSection()
        }
        return tutor
    }

    @Test(arguments: Scene.allCases) func draws(_ scene: Scene) async throws {
        for width in [300, 600] as [CGFloat] {
            for dark in [false, true] {
                let tutor = try await fixture(scene)
                let reader = scene == .setupLoading ? ReaderSession(document: tutor.document, fileURL: tutor.reader.fileURL, page: 1) : tutor.reader
                reader.pageCount = 10
                let view = Hosted(TutorPane(session: reader).environment(tutor.model), width: width, height: 640, dark: dark)
                await view.settle(10)
                if scene == .mastered {
                    tutor.driver.answer("Because large dot products push the softmax into flat regions.")
                    await tutor.settled()
                    await view.settle(30)
                }
                #expect(view.host.fittingSize.width <= width, "\(scene) is wider than its pane")
                view.snapshot("tutor-\(scene.rawValue)-\(Int(width))-\(dark ? "dark" : "light")")
                tutor.model.conversations.stopAll()
            }
        }
    }
}
