import ScholarCore
import SwiftUI

/// A session under way or completed.
struct TutorSessionView: View {
    @Environment(AppModel.self) private var app
    let reader: ReaderSession
    let tutor: TutorSession
    let driver: TutorDriver

    @State private var showsMastered = false

    private var conversation: Conversation { driver.conversation }
    private var reply: StreamingReply { conversation.reply }

    var body: some View {
        VStack(spacing: 0) {
            TutorHeader(tutor: tutor, onEnd: driver.end)
            Hairline()
            if showsMastered {
                Label("Section mastered. Moving to the next.", systemImage: "checkmark.circle.fill")
                    .font(.meta)
                    .foregroundStyle(Color.brand)
                    .padding(.horizontal, Space.m)
                    .padding(.vertical, Space.s)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.opacity)
                Hairline()
            }
            TranscriptView(messages: tutor.messages, reply: reply, pageCount: reader.pageCount, onPage: reader.go(to:)) {
                Text("No messages yet").foregroundStyle(.secondary)
            }
            if tutor.isCompleted {
                Hairline()
                TutorResult(tutor: tutor) {
                    reader.tutorSetup.reset()
                    driver.end()
                }
            } else {
                if needsContinuing { continueBar } else if tutor.canSkipSection, !reply.isActive { skipBar }
                composer
            }
        }
        .task(id: tutor.currentChunk) { await announceSection() }
    }

    /// The tutor owes a message and nothing is fetching it. After a failure the transcript offers the retry.
    private var needsContinuing: Bool {
        guard tutor.awaitsTutor, !reply.isActive else { return false }
        if case .failed = reply.state { return false }
        return true
    }

    private var continueBar: some View {
        HStack(spacing: Space.s) {
            Text(tutor.hasQuestion ? "Your answer has no reply yet." : "The next question is not here yet.")
                .font(.meta)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("Continue") { driver.ask(documentText: reader.text) }
                .buttonStyle(PrimaryButtonStyle())
                // Until there is a model, setting one up has this shortcut.
                .keyboardShortcut(app.modelManager.readiness == .ready ? .init(.return) : nil)
                .help("Ask the tutor to go on (⌘Return)")
        }
        .padding(.horizontal, Space.m)
    }

    private var skipBar: some View {
        let isLast = tutor.currentChunk + 1 >= tutor.chunks.count
        return HStack(spacing: Space.s) {
            Text("You can move on at any time.")
                .font(.meta)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(isLast ? "Finish session" : "Next section", action: driver.skipSection)
                .buttonStyle(SecondaryButtonStyle())
                .keyboardShortcut(.return, modifiers: [.command, .option])
                .help((isLast ? "Finish without mastering this section" : "Leave this section without mastering it") + " (⌥⌘Return)")
        }
        .padding(.horizontal, Space.m)
    }

    private var composer: some View {
        @Bindable var conversation = conversation
        return RequiresModel {
            ComposerView(
                text: $conversation.draft,
                placeholder: tutor.hasQuestion || reply.isActive ? "Type your answer" : "Waiting for a question",
                isAnswering: reply.isActive,
                isEnabled: tutor.hasQuestion || reply.isActive,
                onSend: { driver.answer($0, documentText: reader.text) },
                onStop: reply.stop
            )
        }
    }

    @State private var lastChunk: Int?

    private func announceSection() async {
        defer { lastChunk = tutor.currentChunk }
        guard let lastChunk, tutor.isUnderWay, tutor.currentChunk > lastChunk, !tutor.hasJustSkipped else { return showsMastered = false }
        withAnimation { showsMastered = true }
        AccessibilityNotification.Announcement("Section mastered").post()
        try? await Task.sleep(for: .seconds(2.5))
        // Mastering another section meanwhile starts this again.
        if !Task.isCancelled { withAnimation { showsMastered = false } }
    }
}

private struct TutorHeader: View {
    let tutor: TutorSession
    let onEnd: () -> Void

    private var hasProgress: Bool { tutor.phase == .evaluating && tutor.chunks.count > 1 }
    private var status: String? {
        if tutor.phase == .diagnostic { return "Establishing baseline…" }
        return hasProgress ? "Section \(min(tutor.currentChunk + 1, tutor.chunks.count)) of \(tutor.chunks.count)" : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.s) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: Space.xs) {
                        Text(tutor.scope.isEmpty ? "Whole document" : tutor.scope).font(.paneTitle).help(tutor.scope)
                        Text(tutor.depth.rawValue)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Color.brand)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.brand.opacity(0.12), in: .capsule)
                            .layoutPriority(1)
                    }
                    if let status {
                        Text(status).font(.meta).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                if tutor.isUnderWay {
                    Button("End session", action: onEnd)
                        .buttonStyle(SecondaryButtonStyle())
                        .keyboardShortcut(".", modifiers: [.command, .option])
                        .help("End this session and return to the form (⌥⌘.)")
                        .menuAction(.endTutorSession, run: onEnd)
                }
            }
            if hasProgress {
                Capsule().fill(.primary.opacity(0.1))
                    .overlay(alignment: .leading) {
                        GeometryReader { Capsule().fill(Color.brand).frame(width: $0.size.width * CGFloat(min(tutor.currentChunk, tutor.chunks.count)) / CGFloat(tutor.chunks.count)) }
                    }
                    .frame(height: 4)
                    .accessibilityElement()
                    .accessibilityLabel("Sections mastered")
                    .accessibilityValue("\(tutor.currentChunk) of \(tutor.chunks.count)")
            }
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.s)
    }
}

private struct TutorResult: View {
    let tutor: TutorSession
    let onNew: () -> Void

    private var summary: String {
        let scope = tutor.scope.isEmpty ? "the document" : tutor.scope.prefix(1).lowercased() + tutor.scope.dropFirst()
        let skipped = tutor.skippedSections, count = tutor.chunks.count
        if skipped > 0 {
            guard count > 1 else { return "You finished before the tutor called \(scope) mastered." }
            return "The tutor called \(max(count - skipped, 0)) of \(count) sections of \(scope) mastered. You moved on from the \(skipped == 1 ? "other" : "others")."
        }
        let sections = tutor.chunks.count > 1 ? "all \(tutor.chunks.count) sections of " : ""
        return "You’ve demonstrated \(tutor.depth.rawValue.lowercased())-level understanding of \(sections)\(scope)."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Label(tutor.skippedSections > 0 ? "Session finished" : "Mastery achieved", systemImage: "checkmark.circle.fill")
                .font(.screenTitle)
                .foregroundStyle(Color.brand)
            Text(summary)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("New session", action: onNew)
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.return, modifiers: .command)
                .help("Set up another session (⌘Return)")
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
