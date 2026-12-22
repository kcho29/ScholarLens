import Foundation
import Testing
@testable import ScholarCore

/// 500 documents of 20 pages. Run with optimization:
/// `SCHOLAR_BENCHMARK=1 swift test -c release -Xswiftc -enable-testing --filter SearchBenchmark`
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SCHOLAR_BENCHMARK"] != nil)) struct SearchBenchmark {
    private struct SyntheticExtractor: TextExtracting {
        static let common = ["the", "of", "and", "in", "to", "a", "we", "is", "for", "that", "with", "model", "data", "results", "using", "attention", "network", "learning"]
        static let korean = ["신경망", "학습", "모델", "연구", "데이터", "결과", "언어", "처리", "방법", "실험"]

        func extract(_ document: Document, at url: URL) async throws -> ExtractedDocument {
            var random = Generator(state: UInt64(document.id.dropFirst()) ?? 0)
            let isKorean = random.next() % 5 == 0
            let pages = (1...20).map { number in
                var words: [String] = []
                for _ in 0..<520 {
                    if random.next() % 5 < 2 {
                        words.append(isKorean ? Self.korean[Int(random.next() % 10)] + "을" : Self.common[Int(random.next() % 18)])
                    } else {
                        // Rarer words the higher their number, as in real text.
                        let u = Double(random.next() % 1_000_000 + 1) / 1_000_000
                        words.append(Self.word(Int(pow(60_000, u))))
                    }
                }
                return DocumentText.Page(number: number, text: words.joined(separator: " "))
            }
            return ExtractedDocument(text: DocumentText(pages: pages))
        }

        static func word(_ number: Int) -> String {
            let syllables = ["ba", "con", "de", "ex", "for", "gra", "hi", "in", "ju", "ka", "lo", "me", "ni", "op", "pre", "qua", "re", "sta", "tra", "un", "ver", "wi", "xe", "yo", "zi"]
            var number = number, word = ""
            repeat { word += syllables[number % 25]; number /= 25 } while number > 0
            return word
        }
    }

    private struct Generator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    @Test func measure() async throws {
        let folder = try TemporaryFolder()
        let store = InMemoryStore(), index = LibraryIndex(root: folder.url)
        let documents = (0..<500).map { Document(id: "d\($0)", name: "\($0).pdf", kind: .pdf, addedAt: Date(timeIntervalSinceReferenceDate: Double($0))) }
        let clock = ContinuousClock()
        let queries = ["a", "at", "att", "atte", "attention", "attention n", "attention net", "attention network model", "the of and", "the data results of learning", "\"attention network\"", "\"the model\" data",
                       "conpre", "consta re", "zi", "신", "신경", "신겨", "신경망", "신경망 학습", "데이터 모", "을", "x", "2017", "nothinglikethis", "attention nothinglikethis"]

        func measure(_ label: String, rounds: Int) async throws {
            var all: [(String, Double)] = []
            for round in 0..<rounds {
                for query in queries {
                    let time = try await clock.measure { _ = try await index.search(query) }
                    if round > 0 { all.append((query, time / .milliseconds(1))) }
                }
            }
            let sorted = all.map(\.1).sorted()
            print("\(label): median \(sorted[sorted.count / 2]) ms, 95th percentile \(sorted[sorted.count * 95 / 100]) ms, worst \(sorted[sorted.count - 1]) ms")
            for query in queries {
                let times = all.filter { $0.0 == query }.map(\.1).sorted()
                print("   \(query): \(times[times.count / 2])")
            }
        }

        let started = clock.now
        index.follow(documents, in: store, using: SyntheticExtractor())
        try await Task.sleep(for: .seconds(1.5))
        try await measure("While indexing", rounds: 4)
        await index.waitUntilIdle()
        print("Indexing: \(clock.now - started)")
        let files = folder.files().map { ($0, (try? FileManager.default.attributesOfItem(atPath: folder.url.appending(path: $0).path(percentEncoded: false))[.size] as? Int) ?? 0) }
        print("Files: \(files)")
        try await measure("Idle", rounds: 11)
        let again = clock.now
        let relaunched = LibraryIndex(root: folder.url)
        relaunched.follow(documents, in: store, using: SyntheticExtractor())
        await relaunched.waitUntilIdle()
        print("Nothing changed at the next launch: \(clock.now - again)")
    }
}
