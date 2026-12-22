import Foundation
import Observation
import ScholarCore

/// An answer as it arrives. Belongs to a `Conversation`, so it finishes in the chat where it began
/// even when that chat is not on screen.
@MainActor @Observable
public final class StreamingReply {
    public enum State: Equatable, Sendable {
        case idle
        /// Asked, but no text yet.
        case waiting
        case streaming
        case finished
        case stopped
        case failed(String)
    }

    public typealias Source = @MainActor () -> AsyncThrowingStream<ChatEvent, Error>

    public private(set) var state = State.idle
    /// The Markdown so far. Changes at most once per frame.
    public private(set) var text = ""
    /// True when the model stopped at its length limit.
    public private(set) var isCutOff = false
    /// The saved message gets this id, so the transcript keeps its place when the answer is done.
    public private(set) var messageID = UUID().uuidString

    private(set) var document = MarkdownDocument()

    public var isActive: Bool { state == .waiting || state == .streaming }

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var publishing: Task<Void, Never>?
    /// Everything received, which can be a frame ahead of `text`.
    @ObservationIgnored private var received = ""
    @ObservationIgnored private var markdown = MarkdownStream(pageCount: 0)
    @ObservationIgnored private var pageCount = 0
    @ObservationIgnored private var documents = LinkedDocuments.none
    @ObservationIgnored private var source: Source?
    @ObservationIgnored private var onEnd: ((ChatMessage) -> Void)?
    @ObservationIgnored private var onNothing: ((String?) -> Void)?

    public init() {}

    deinit { task?.cancel() }

    /// Starts an answer. Does nothing while another is on its way.
    /// - Parameters:
    ///   - pageCount: Pages that references in the answer may link to.
    ///   - source: Makes the request. Called again by `retry()`, so read fresh settings inside it.
    ///   - onEnd: Saves the answer when it is complete or stopped with some text. Not called for
    ///     failures, which are never part of the conversation. Capture the chat's key, not the view.
    ///   - onNothing: Called instead when it failed, with the reason, or was stopped before the first word.
    @discardableResult
    public func start(pageCount: Int = 0, _ source: @escaping Source, onEnd: @escaping @MainActor (ChatMessage) -> Void, onNothing: (@MainActor (String?) -> Void)? = nil) -> Bool {
        guard !isActive else { return false }
        self.pageCount = pageCount
        self.source = source
        self.onEnd = onEnd
        self.onNothing = onNothing
        run()
        return true
    }

    /// For a chat about several documents: where page references lead. Can change while the answer arrives.
    public func link(to documents: LinkedDocuments) {
        guard documents != self.documents else { return }
        self.documents = documents
        guard isActive else { return }
        markdown = MarkdownStream(pageCount: pageCount, documents: documents)
        document = markdown.update(text, isComplete: false)
    }

    /// Asks again after a failure, or for an answer that was discarded.
    public func retry() {
        guard !isActive, source != nil else { return }
        run()
    }

    /// Ends the answer and keeps the text that has arrived.
    public func stop() {
        guard isActive else { return }
        end(.stopped)
    }

    /// Ends the answer and throws it away.
    public func cancel() {
        task?.cancel()
        publishing?.cancel()
        (task, publishing, source, onEnd, onNothing) = (nil, nil, nil, nil, nil)
        reset()
        state = .idle
    }

    private func reset() {
        received = ""
        text = ""
        isCutOff = false
        document = MarkdownDocument()
        markdown = MarkdownStream(pageCount: pageCount, documents: documents)
        messageID = UUID().uuidString
    }

    private func run() {
        guard let source else { return }
        reset()
        state = .waiting
        let events = source(), id = messageID
        task = Task { [weak self] in
            do {
                for try await event in events {
                    guard let self, self.messageID == id, self.isActive else { return }
                    self.receive(event)
                }
                guard let self, self.messageID == id, self.isActive else { return }
                let isBlank = self.received.allSatisfy(\.isWhitespace)
                self.end(isBlank ? .failed("The model sent an empty answer. Try again.") : .finished)
            } catch {
                guard let self, self.messageID == id, self.isActive else { return }
                self.end(.failed(error.localizedDescription))
            }
        }
    }

    private func receive(_ event: ChatEvent) {
        switch event {
        case .text(let delta): received += delta
        case .replace(let whole): received = whole
        case .cutOff: isCutOff = true; return
        }
        guard publishing == nil else { return }
        // Tokens can arrive faster than the screen refreshes.
        publishing = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(16))
            guard !Task.isCancelled else { return }
            self?.publishing = nil
            self?.publish(isComplete: false)
        }
    }

    private func publish(isComplete: Bool) {
        guard isComplete || received != text else { return }
        text = received
        document = markdown.update(received, isComplete: isComplete)
        if state == .waiting, !text.allSatisfy(\.isWhitespace) { state = .streaming }
    }

    private func end(_ outcome: State) {
        task?.cancel()
        publishing?.cancel()
        (task, publishing) = (nil, nil)
        publish(isComplete: true)
        state = outcome
        if case .failed(let reason) = outcome {
            onNothing?(reason)
            return
        }
        guard !received.allSatisfy(\.isWhitespace) else {
            onNothing?(nil)
            return
        }
        // The transcript shows the saved message next. This spares it building the same thing again.
        document.remember(as: text, pageCount: pageCount, documents: documents)
        onEnd?(ChatMessage(id: messageID, role: .assistant, content: text))
    }
}
