import Foundation
import Testing
@testable import ScholarCore

private func events(_ text: String) -> [String] {
    var parser = ServerSentEventParser()
    var found = Data(text.utf8).compactMap { parser.append($0) }
    if let last = parser.finish() { found.append(last) }
    return found.map(\.data)
}

@Test(arguments: ["\n", "\r\n", "\r"])
func readsEventsWithAnyLineEnding(_ newline: String) {
    let text = [": keep-alive", "data: {\"a\":1}", "", "id: 7", "data:{\"b\":\"é👩‍🔬\"}", "", "data: [DONE]", "", ""].joined(separator: newline)
    #expect(events(text) == ["{\"a\":1}", "{\"b\":\"é👩‍🔬\"}", "[DONE]"])
}

@Test func readsUntidyEventStreams() {
    #expect(events("\u{FEFF}data: {\"a\":1}\n\n") == ["{\"a\":1}"])
    #expect(events("data: {\"a\":1}\ndata: {\"b\":2}\n") == ["{\"a\":1}", "{\"b\":2}"], "no blank lines")
    #expect(events("data: {\"a\":\ndata: 1}\n\n") == ["{\"a\":\n1}"], "one event over two lines")
    #expect(events("data: {\"a\":1}") == ["{\"a\":1}"], "no final newline")
    #expect(events(": only a comment\n\n\n") == [])
    #expect(events("error: {\"message\":\"x\"}\n\n") == ["{\"message\":\"x\"}"])
}

private func filtered(_ text: String, by size: Int) -> String {
    var filter = ReasoningFilter()
    var rest = Substring(text)
    var result = ""
    while !rest.isEmpty {
        result += filter.append(String(rest.prefix(size)))
        rest = rest.dropFirst(size)
    }
    return result + filter.finish()
}

@Test(arguments: [1, 2, 3, 7, 1000])
func hidesReasoningAtTheStartOnly(size: Int) {
    #expect(filtered("<think>hmm </thin </think>\n\nAnswer", by: size) == "Answer")
    #expect(filtered("\n<thinking>a</thinking><think>b</think>Answer", by: size) == "Answer")
    #expect(filtered("[THINK]a[/THINK]Answer", by: size) == "Answer")
    #expect(filtered("The <think> tag</think> is", by: size) == "The <think> tag</think> is")
    #expect(filtered("  <thin", by: size) == "  <thin")
    #expect(filtered("<think>never closed", by: size) == "")
    #expect(filtered("\n\nHi", by: size) == "\n\nHi")
}

struct TutorParserTests {
    /// Feeds the text in pieces of every size and checks nothing hidden is ever shown.
    private func parse(_ raw: String, neverShowing secrets: [String] = ["SECRET", "CONTINUE", "MASTERED", "<eval", "<stat", "<resp", "</"]) -> TutorReply {
        var replies: Set<TutorReply> = []
        for size in 1...max(raw.count, 1) {
            var parser = TutorReplyParser()
            var rest = Substring(raw)
            var last = ""
            while !rest.isEmpty {
                if let visible = parser.append(String(rest.prefix(size))) {
                    for secret in secrets { #expect(!visible.contains(secret), "\(raw) by \(size): \(visible)") }
                    #expect(visible != last)
                    last = visible
                }
                rest = rest.dropFirst(size)
            }
            let reply = parser.finish()
            for secret in secrets { #expect(!reply.content.contains(secret), "\(raw): \(reply.content)") }
            replies.insert(reply)
        }
        #expect(replies.count == 1, "the result must not depend on how the text was split")
        return replies.first ?? TutorReply(content: "", evaluationState: "", status: .continue)
    }

    @Test func wellFormed() {
        let reply = parse("<evaluation>SECRET a</evaluation>\n<response>What is **b**? 🎉</response>\n<status>CHUNK_MASTERED</status>")
        #expect(reply.content == "What is **b**? 🎉")
        #expect(reply.evaluationState == "SECRET a")
        #expect(reply.status == .chunkMastered)
        #expect(reply.raw.hasSuffix("</status>"))
    }

    @Test func showsTextWhileItStreams() {
        var parser = TutorReplyParser()
        #expect(parser.append("<evaluation>SECRET</evaluation><response>Wha") == "Wha")
        #expect(parser.append("t is") == "What is")
        #expect(parser.append(" it?</re") == "What is it?")
        #expect(parser.append("sponse><status>CONTINUE") == nil)
    }

    @Test(arguments: [
        "<evaluation>SECRET</evaluation><response>Q?<status>CONTINUE</status>",
        "<evaluation>SECRET</evaluation><response>Q?",
        "<evaluation>SECRET</evaluation><response>Q?</resp",
        "<evaluation>SECRET <response>Q?</response><status>CONTINUE</status>",
        "<evaluation>I will use <response> SECRET</evaluation><response>Q?</response>",
        "<EVALUATION>SECRET</EVALUATION>< response >Q?</ Response ><Status>CONTINUE</Status>",
        "<response>Q?</response><evaluation>SECRET</evaluation><status>CONTINUE",
        "<response>Q?<evaluation>SECRET</evaluation></response>",
        "<evaluation>SECRET</evaluation>Q?<status>CONTINUE</status>",
        "<evaluation>SECRET</evaluation>Q?</response><status>CONTINUE",
        "SECRET</evaluation>Q?<stat",
        "Q?\n<status>CONTINUE",
        "Q?\nCONTINUE",
        "<status>CONTINUE</status>\nQ?",
        "<status>CONTINUE\nQ?",
        "Q?\n<evaluation>SECRET",
        "Q?",
    ])
    func malformed(raw: String) {
        let reply = parse(raw)
        #expect(reply.content == "Q?")
        #expect(reply.status == .continue)
    }

    @Test func onlyHiddenText() {
        #expect(parse("<evaluation>SECRET").content == "")
        #expect(parse("<evaluation>SECRET</evaluation><status>CONTINUE</status>").content == "")
        #expect(parse("").content == "")
    }

    @Test func keepsMathsAndMarkup() {
        #expect(parse("<response>If a < b, is x<sup>2</sup> <= y?</response>", neverShowing: ["</resp"]).content == "If a < b, is x<sup>2</sup> <= y?")
        #expect(parse("<response>Is a < b", neverShowing: []).content == "Is a < b")
    }

    /// Small models copy the brackets of the format they are shown.
    @Test func dropsBracketsAroundTheWholeText() {
        #expect(parse("<evaluation>SECRET</evaluation><response>[Hello! What is [1]?]</response>").content == "Hello! What is [1]?")
        #expect(parse("<response>[Never closed").content == "Never closed")
        #expect(parse("<response>[Page 3] says so.</response>").content == "[Page 3] says so.")
        #expect(parse("<response>See [Page 3]</response>").content == "See [Page 3]")
        #expect(parse("<response>[1] or [2]?</response>").content == "[1] or [2]?")
    }

    @Test func statuses() {
        // Small models copy the description of the status, which names both.
        #expect(parse(#"<response>Q?</response><status>[Output "CONTINUE" if I still need the answer, or "DIAGNOSTIC_COMPLETE" once I have assessed it.]</status>"#).status == .continue)
        #expect(TutorReplyParser.normalizedStatus("  chunk_mastered\n") == .chunkMastered)
        #expect(TutorReplyParser.normalizedStatus("\"Chunk Mastered\".") == .chunkMastered)
        #expect(TutorReplyParser.normalizedStatus("[DIAGNOSTIC-COMPLETE]") == .diagnosticComplete)
        #expect(TutorReplyParser.normalizedStatus("not chunk_mastered") == nil)
        #expect(parse("<response>Q?</response><status>CHUNK_MASTERED").status == .chunkMastered)
        #expect(parse("<response>Q?</response><status>whatever</status>").status == .continue)
        #expect(parse("<response>Q?</response>\nCHUNK_MASTERED").status == .chunkMastered)
    }
}
