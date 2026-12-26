import ScholarCore
import SwiftUI

/// Questions about all documents in the open document's project, or in the whole library.
struct ProjectChatPane: View {
    @Environment(AppModel.self) private var model
    let session: ReaderSession

    var body: some View {
        let scope = ProjectChatScope.of(model)
        let project = model.documents.first { $0.id == session.document.id }?.projectID.flatMap { id in model.projects.first { $0.id == id } }
        let chat = ProjectChat.of(scope.coversLibrary ? nil : project?.id, in: model)
        ProjectChatContent(session: session, chat: chat, project: project, scope: scope).id(chat.key)
    }
}

struct ProjectChatContent: View {
    @Environment(AppModel.self) private var model
    @Bindable var session: ReaderSession
    let chat: ProjectChat
    /// The project of the open document, which is not what the chat covers when the reader chose everything.
    let project: Project?
    let scope: ProjectChatScope

    private var reply: StreamingReply { chat.conversation.reply }
    private var messages: [ChatMessage] { model.chats[chat.key] ?? [] }

    /// What page links depend on.
    private struct LinkInputs: Equatable {
        var documents: [Document]
        var hasMessages: Bool
    }

    var body: some View {
        let documents = model.documents(in: chat.projectID)
        VStack(spacing: 0) {
            ChatHeader(canClear: !messages.isEmpty, onClear: chat.clear) {
                header(count: documents.count)
            } trailing: {
                spoilerGuardButton
            }
            Hairline()
            TranscriptView(
                messages: messages, reply: reply, documents: chat.links, onDocumentPage: open,
                onQuote: { session.pendingQuote = $0 }, onRetry: chat.answerAgain
            ) {
                ChatInvitation(title: "Ask questions about your documents", detail: invitation)
            }
            if let reading = chat.reading, reply.state == .waiting {
                ChatNotice(text: "Reading \(min(reading.done + 1, reading.total)) of \(reading.total) documents…", symbol: "doc.text.magnifyingglass")
            } else if !chat.unreadable.isEmpty {
                ChatNotice(text: Self.unreadable(chat.unreadable), symbol: "exclamationmark.triangle").help(chat.unreadable.joined(separator: "\n"))
            }
            composer
        }
        .task(id: LinkInputs(documents: documents, hasMessages: !messages.isEmpty)) { await chat.updateLinks() }
    }

    private var composer: some View {
        @Bindable var conversation = chat.conversation
        return RequiresModel {
            UnansweredRow(messages: messages, reply: reply, onAnswer: chat.answerLast)
            ComposerView(
                text: $conversation.draft, quote: $session.pendingQuote, placeholder: "Ask about your documents…", isAnswering: reply.isActive,
                onSend: chat.ask, onStop: reply.stop
            )
        }
    }

    private var spoilerGuardButton: some View {
        let isOn = model.settings.spoilerGuardInProjectChat
        return Button {
            model.updateSettings { $0.spoilerGuardInProjectChat.toggle() }
        } label: {
            ToolLabel("Spoiler Guard", isOn ? "shield.lefthalf.filled" : "shield.slash", false)
        }
        .buttonStyle(ToolButtonStyle(isOn: isOn))
        .accessibilityLabel(isOn ? "Spoiler Guard on" : "Spoiler Guard off")
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .help(isOn ? "Spoiler Guard is on: documents you are partway through stop at your page. Click to turn off." : "Spoiler Guard is off. Click to stop documents you are partway through at your page.")
    }

    @ViewBuilder private func header(count: Int) -> some View {
        let title = Self.title(project: chat.projectID == nil ? nil : project?.name)
        HStack(spacing: Space.xs) {
            scopeMenu(title)
            // Beside the title, so that a long project name cannot push it out.
            Text("\(count)").font(.meta).foregroundStyle(Color.secondaryText).monospacedDigit().layoutPriority(1).accessibilityLabel("^[\(count) document](inflect: true)")
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private func scopeMenu(_ title: String) -> some View {
        if let project {
            Menu {
                Picker("Search in", selection: Binding(get: { scope.coversLibrary }, set: { scope.coversLibrary = $0 })) {
                    Text("“\(project.name)”").tag(false)
                    Text("All documents").tag(true)
                }
                .pickerStyle(.inline)
            } label: {
                HStack(spacing: 6) {
                    Text(title).lineLimit(1).truncationMode(.middle)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(Color.secondaryText)
                }
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(ToolButtonStyle())
            .accessibilityLabel(title)
            .help("Choose which documents to search")
        } else {
            Text(title)
        }
    }

    static func title(project: String?) -> String {
        project.map { "Searching in “\($0)”" } ?? "Searching across all documents"
    }

    static func unreadable(_ names: [String]) -> String {
        let shown = names.count > 3 ? Array(names.prefix(2)) : names
        let rest = names.count - shown.count
        return "Not used, because no text could be read: " + shown.joined(separator: ", ") + (rest > 0 ? " and \(rest) more" : "")
    }

    private var invitation: String {
        "Every document here is searched, also those you have not opened."
            + (model.settings.spoilerGuardInProjectChat ? "\nSpoiler Guard is on: documents you are partway through stop at your page." : "")
    }

    private func open(_ documentID: String, page: Int) {
        guard let document = model.documents.first(where: { $0.id == documentID }) else { return }
        // Otherwise a document from a project would swap this chat for that project's.
        if chat.projectID == nil { scope.coversLibrary = true }
        model.open(document)
        model.reader?.go(to: page)
    }
}
