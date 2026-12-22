import Foundation
import ScholarCore
import SwiftUI
import Testing
@testable import ScholarUI

/// Prints the cost of a 4,000-token answer. Run with `-c release` for numbers worth quoting.
@MainActor @Suite(.serialized) struct StreamingCost {
    private static let tokens: [String] = {
        var text = "", section = 1
        while text.utf8.count < 16_000 {
            text += Sample.rich.replacing("Attention, briefly", with: "Part \(section)") + "\n\n"
            section += 1
        }
        let characters = Array(text)
        return stride(from: 0, to: characters.count, by: 4).map { String(characters[$0..<min($0 + 4, characters.count)]) }.prefix(4000).map { $0 }
    }()

    private func cpuTime() -> Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e6 }

    @Test func parsing() {
        _ = MarkdownDocument.parsed(Sample.rich, pageCount: 1)
        let stream = MarkdownStream(pageCount: 0)
        var text = "", slowest = 0.0
        let start = cpuTime()
        for token in Self.tokens {
            text += token
            let before = cpuTime()
            _ = stream.update(text, isComplete: false)
            slowest = max(slowest, cpuTime() - before)
        }
        let total = cpuTime() - start
        let once = cpuTime()
        _ = MarkdownStream(pageCount: 0).update(text, isComplete: true)
        print("PERF parsing \(Self.tokens.count) tokens, one update each: \(total) ms, slowest \(slowest) ms; whole answer once: \(cpuTime() - once) ms")
        // Parsing everything on every token would cost thousands of times a single pass.
        #expect(total < 4000)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SCHOLARLENS_PERF"] != nil)) func onScreen() async {
        let reply = StreamingReply()
        let (events, feed) = AsyncThrowingStream<ChatEvent, Error>.makeStream()
        reply.start({ events }) { _ in }
        let view = Hosted(TranscriptView(messages: [ChatMessage(role: .user, content: "?")], reply: reply) { EmptyView() }, width: 380, height: 700)
        await view.settle()
        let start = cpuTime(), clock = ContinuousClock.now
        var slowest = 0.0, frames = 0
        for (index, token) in Self.tokens.enumerated() {
            feed.yield(.text(token))
            // 250 tokens a second, faster than any local model: one token every 4 ms.
            guard index.isMultiple(of: 4) else { continue }
            try? await Task.sleep(until: clock + .milliseconds(4 * index))
            let before = cpuTime()
            view.host.layoutSubtreeIfNeeded()
            view.host.displayIfNeeded()
            slowest = max(slowest, cpuTime() - before)
            frames += 1
        }
        feed.finish()
        await view.settle()
        print("PERF on screen: \(cpuTime() - start) ms of main thread time over \(ContinuousClock.now - clock), \(frames) frames, slowest layout \(slowest) ms")
    }
}
