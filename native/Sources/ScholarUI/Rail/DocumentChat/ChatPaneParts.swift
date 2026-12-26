import ScholarCore
import SwiftUI

extension AppModel {
    /// Adds to a saved chat as it is at this moment. Ignored once its document or project is gone.
    func append(_ message: ChatMessage, to key: ChatKey) {
        switch key {
        case .document(let id): guard documents.contains(where: { $0.id == id }) else { return }
        case .project(let id): guard key == .wholeLibrary || projects.contains(where: { $0.id == id }) else { return }
        }
        setChat((chats[key] ?? []) + [message], for: key)
    }

    /// Takes back the last answer, to ask for another. False when it is not the last message.
    func removeLastAnswer(_ message: ChatMessage, from key: ChatKey) -> Bool {
        guard var messages = chats[key], messages.last?.id == message.id, message.role == .assistant else { return false }
        messages.removeLast()
        guard messages.last?.role == .user else { return false }
        setChat(messages, for: key)
        return true
    }

    /// Puts back an answer that no other took the place of, and says why there is none.
    func restoreAnswer(_ message: ChatMessage, to key: ChatKey, after reason: String?, _ reply: StreamingReply) {
        guard let last = chats[key]?.last, last.role == .user else { return }
        append(message, to: key)
        endAskingAgain(reason, reply)
    }

    func endAskingAgain(_ reason: String?, _ reply: StreamingReply) {
        reply.cancel()
        if let reason { errorMessage = "There is no new answer, so the one before was kept. \(reason)" }
    }
}

extension ChatKey {
    /// The project chat over every document. No project has an empty id.
    static let wholeLibrary = ChatKey.project("")
}

/// How much of a long chat is sent. It starts with everything and shrinks when the model has no room for it. What was
/// left out once stays out, so that the next requests start alike and a local server can reuse its work.
struct ChatRoom {
    /// The first message that is still sent.
    private var start: String?
    /// Divides the usual amount of document text.
    private(set) var share = 1

    func recent(_ history: [ChatMessage]) -> [ChatMessage] { Array(history[(history.firstIndex { $0.id == start } ?? 0)...]) }

    /// Leaves out the older half of the messages. With only the question left, it is the document text that gets less
    /// space. False when nothing is left to save.
    mutating func shrink(_ history: [ChatMessage]) -> Bool {
        let sent = recent(history)
        if let next = sent.dropFirst(max(sent.count / 2, 1)).first(where: { $0.role == .user }) {
            start = next.id
            return true
        }
        guard share < 4 else { return false }
        share *= 2
        return true
    }
}

enum PreparedAnswer {
    /// Prepares a request, which may take a while, and passes on its answer. Many models cannot see pictures, so
    /// a refused one is left out rather than reported. When there is too much to read, `shrink` makes the next request
    /// smaller, until it returns false.
    static func events(
        from chat: any ChatService, settings: @escaping @MainActor () -> AppSettings,
        _ prepare: @escaping @MainActor () async throws -> ChatRequest, shrink: @escaping @MainActor () -> Bool
    ) -> AsyncThrowingStream<ChatEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var request = try await prepare(), hasText = false, isDone = false
                    while !isDone {
                        try Task.checkCancellation()
                        do {
                            for try await event in await chat.events(request, settings: settings()) {
                                hasText = true
                                continuation.yield(event)
                            }
                            isDone = true
                        } catch ChatError.imagesUnsupported where request.image != nil {
                            request.image = nil
                        } catch ChatError.contextTooLong {
                            if await shrink() {
                                request = try await prepare()
                                // The answer ran into the end of the context. It starts again.
                                if hasText { continuation.yield(.replace("")) }
                            } else if hasText {
                                continuation.yield(.cutOff)
                                isDone = true
                            } else {
                                throw ChatError.contextTooLong
                            }
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error is CancellationError ? nil : error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// The row above a chat, under the tabs: what it is about, optional controls, and the button that clears it.
struct ChatHeader<Title: View, Trailing: View>: View {
    let canClear: Bool
    let onClear: () -> Void
    @ViewBuilder let title: Title
    @ViewBuilder let trailing: Trailing
    @State private var isConfirming = false

    init(
        canClear: Bool,
        onClear: @escaping () -> Void,
        @ViewBuilder title: () -> Title,
        @ViewBuilder trailing: () -> Trailing = { EmptyView() }
    ) {
        self.canClear = canClear
        self.onClear = onClear
        self.title = title()
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: Space.s) {
            title
                .font(.documentTitle)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            trailing
            Menu {
                Button("Clear chat…", systemImage: "trash", role: .destructive) { isConfirming = true }
                    .keyboardShortcut("k", modifiers: [.command, .shift])
            } label: {
                Label("Chat options", systemImage: "ellipsis").labelStyle(.iconOnly)
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(ToolButtonStyle())
            .fixedSize()
            .accessibilityLabel("Chat options")
            .help("Chat options")
            .menuAction(.clearChat, isEnabled: canClear) { isConfirming = true }
            .disabled(!canClear)
            .opacity(canClear ? 1 : 0)
            .accessibilityHidden(!canClear)
        }
        .padding(.leading, Space.m)
        // The symbol, not the edge of its button, ends where the tabs do.
        .padding(.trailing, Space.xs)
        .padding(.vertical, Space.s - Space.xxs)
        .confirmationDialog("Clear this chat?", isPresented: $isConfirming) {
            Button("Clear chat", role: .destructive, action: onClear)
        } message: {
            Text("Its questions and answers are deleted. You can’t undo this.")
        }
    }
}

/// Offers to send a question again that was left without an answer. A failure has its own button.
struct UnansweredRow: View {
    let messages: [ChatMessage]
    let reply: StreamingReply
    let onAnswer: () -> Void

    var body: some View {
        if messages.last?.role == .user, !reply.isActive, !hasFailed {
            HStack(spacing: Space.s) {
                Text("This question has not been answered.").font(.meta).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button("Answer", action: onAnswer).buttonStyle(SecondaryButtonStyle()).controlSize(.small).help("Send this question again")
            }
            .chatColumn()
            .padding(.top, Space.s)
        }
    }

    private var hasFailed: Bool { if case .failed = reply.state { true } else { false } }
}

/// What an empty chat says, with a few questions to begin with where there is room for them.
struct ChatInvitation: View {
    let title: String
    let detail: String
    var questions: [String] = []
    var onAsk: (String) -> Void = { _ in }

    var body: some View {
        if questions.isEmpty {
            EmptyPane(title, symbol: "bubble.left.and.text.bubble.right", detail: detail)
        } else {
            ViewThatFits(in: .vertical) {
                EmptyPane(title, symbol: "bubble.left.and.text.bubble.right", detail: detail) {
                    VStack(spacing: Space.s) {
                        ForEach(questions, id: \.self) { question in
                            Button(question) { onAsk(question) }.buttonStyle(SuggestionStyle()).help("Ask this question")
                        }
                    }
                }
                EmptyPane(title, symbol: "bubble.left.and.text.bubble.right", detail: detail)
            }
        }
    }
}

/// A line above the composer about what the next answer can or cannot use.
struct ChatNotice: View {
    let text: String
    var symbol = "info.circle"

    var body: some View {
        Label(text, systemImage: symbol)
            .font(.meta)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            // No `fixedSize` here: in a window its height never settles, and AppKit ends the app.
            .chatColumn()
            .padding(.top, Space.s)
    }
}
