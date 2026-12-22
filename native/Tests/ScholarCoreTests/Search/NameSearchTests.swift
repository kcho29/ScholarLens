import Foundation
import Testing
@testable import ScholarCore

struct NameSearchTests {
    private let search = NameSearch()

    /// The matching names, best first.
    private func find(_ query: String, _ names: String...) async throws -> [String] {
        let matches = try await search.matches(for: query, in: names)
        return zip(names, matches).compactMap { name, match in match.map { (name, $0.score) } }.sorted { $0.1 > $1.1 }.map(\.0)
    }

    @Test func findsPartsInitialsAndGaps() async throws {
        let paper = "Attention Is All You Need.pdf"
        for query in ["att", "need att", "aiayn", "allyou", "ATTENTION is", "attn need", "ten"] {
            #expect(try await find(query, paper) == [paper], "\(query)")
        }
        for query in ["cat", "zz", "need more", "edeen", "-", "", "  "] {
            #expect(try await find(query, paper) == [], "\(query)")
        }
        #expect(try await find("trnsformer", "Transformers.pdf") == ["Transformers.pdf"])
        #expect(try await find("ml", "small.pdf", "Machine Learning.pdf") == ["Machine Learning.pdf"])
        #expect(try await find("resnet 50", "ResNet50.pdf") == ["ResNet50.pdf"])
        #expect(try await find("schrodinger", "Schrödinger.pdf") == ["Schrödinger.pdf"])
    }

    @Test func putsBetterMatchesFirst() async throws {
        #expect(try await find("net", "Magnetic fields", "Deep networks", "Networks", "Net") == ["Net", "Networks", "Deep networks", "Magnetic fields"])
    }

    @Test func findsKoreanWhileItIsTyped() async throws {
        let name = "신경망 강의.pdf"
        for query in ["ㅅ", "시", "신", "신ㄱ", "신겨", "신경", "강의 신경", "ㅅㄱㅁ", "신경망강"] {
            #expect(try await find(query, name) == [name], "\(query)")
        }
        #expect(try await find("신경", name.decomposedStringWithCanonicalMapping).count == 1)
        #expect(try await find("간", "가나다") == ["가나다"])
        #expect(try await find("신문", name) == [])
        #expect(try await find("学習", "機械学習入門") == ["機械学習入門"])
    }

    @Test func marksWhatMatched() async throws {
        let name = "Café: Neural 신경망"
        let match = try await search.matches(for: "caf n 신", in: [name])[0]
        #expect(match?.matches.map { String(name[$0]) } == ["Caf", "N", "신"])
    }

    @Test func copesWithOddInput() async throws {
        let names = ["", ".", "🙂", String(repeating: "a", count: 5000), "a\0b"]
        for query in ["a", "🙂", "\0", String(repeating: "a", count: 5000), "\"'*"] { _ = try await search.matches(for: query, in: names) }
    }
}
