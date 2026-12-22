import Foundation
import Testing
@testable import ScholarCore

struct SearchTokenizerTests {
    private func words(_ text: String) -> [String] {
        var tokenizer = SearchTokenizer()
        let split = tokenizer.tokenize(SearchTokenizer.normalized(text))
        return split.tokens.map { String(decoding: split.word($0), as: UTF8.self) }
    }

    @Test(arguments: [
        ("Self-Attention, 2017!", ["self", "attention", "2017"]),
        ("Schrödinger NAÏVE façade", ["schrodinger", "naive", "facade"]),
        ("Schro\u{308}dinger", ["schrodinger"]),
        ("Łukasz Erdős Straße Ørsted", ["lukasz", "erdos", "strasse", "orsted"]),
        ("eﬃcient ﬁeld", ["efficient", "field"]),
        ("ＦＵＬＬ　ｗｉｄｔｈ", ["full", "width"]),
        ("𝑥² and x₂", ["x2", "and", "x2"]),
        ("BERT모델", ["bert", "모", "델"]),
        ("\u{1109}\u{1175}\u{11AB}", ["신"]),
        ("機械学習です", ["機", "械", "学", "習", "で", "す"]),
        ("ｶﾞｲﾄﾞ", ["ガ", "イ", "ド"]),
        ("か が", ["か", "が"]),
        ("Привет Йод ΛΌΓΟΣ λόγος", ["привет", "иод", "λογοσ", "λογοσ"]),
        ("مُحَمَّد שָׁלוֹם", ["محمد", "שלום"]),
        ("हिन्दी", ["हिन्दी"]),
        ("co\u{AD}operate zero\u{200B}width", ["cooperate", "zerowidth"]),
        ("½ ① 🙂 \u{E000} \0", ["1"]),
        ("", []),
    ])
    func foldsAndSplits(_ text: String, _ expected: [String]) { #expect(words(text) == expected) }

    @Test func rejoinsWordsBrokenAtTheEndOfALine() {
        #expect(words("the trans-\nformer uses atten- tion") == ["the", "trans", "former", "uses", "atten", "tion", "\u{E000}", "transformer", "attention"])
        #expect(words("pages 3- 4, a - b, x-y") == ["pages", "3", "4", "a", "b", "x", "y"])
    }

    @Test func remembersWhereWordsCameFrom() {
        var tokenizer = SearchTokenizer()
        let text = "(Café) 신경망 ﬁn"
        let utf8 = Array(text.utf8)
        let split = tokenizer.tokenize(text)
        #expect(split.tokens.map { String(decoding: utf8[$0.source], as: UTF8.self) } == ["Café", "신", "경", "망", "ﬁn"])
    }
}

struct SearchQueryTests {
    private func query(_ text: String) -> SearchQuery {
        var tokenizer = SearchTokenizer()
        return SearchQuery(text, tokenizer: &tokenizer)
    }

    @Test func readsWordsAndQuotes() {
        #expect(query("Deep learn").expression == #""deep"* AND "learn"*"#)
        #expect(query(#"net "Deep Learning" x-ray"#).expression == #""net"* AND "deep learning" AND "x ray"*"#)
        #expect(query("“deep learn”").expression == #""deep learn""#)
        #expect(query(#""deep lea"#).expression == #""deep lea"*"#)
        #expect(query("신경망").expression == #""신 경 망""#)
        #expect(query("deep Deep").expression == #""deep"*"#)
    }

    @Test(arguments: ["", "  ", "\"", "\"\"", "*", "-- ;", "( ) : ^", "ㄱ", "\0", "🙂"])
    func nothingToSearchFor(_ text: String) { #expect(query(text).expression == nil) }

    @Test func unfinishedKoreanMatchesWhatItMayBecome() {
        let expression = query("신겨").expression ?? ""
        #expect(expression.contains("\"신 겨\"") && expression.contains("\"신 경\"") && !expression.contains("\"신 고\""))
        #expect(query("신경ㅁ").expression == #""신 경""#)
        #expect(query("\"나무\"").expression == #""나 무""#)
    }

    @Test func enormousInputIsCut() {
        #expect(query(String(repeating: "word", count: 100_000)).phrases.count == 1)
        #expect(query((0..<1000).map(String.init).joined(separator: " ")).phrases.count == 16)
    }
}

struct SearchSnippetTests {
    private func snippet(_ page: String, _ text: String) -> SearchSnippet? {
        var tokenizer = SearchTokenizer()
        let query = SearchQuery(text, tokenizer: &tokenizer)
        return SearchSnippet(page: page, query: query, tokenizer: &tokenizer)
    }

    @Test func marksEveryMatch() {
        let result = snippet("The Transformer  relies on\nself-attention. Transformers scale.", "transf \"self attention\"")
        #expect(result?.text == "The Transformer relies on self-attention. Transformers scale.")
        #expect(result?.marked == ["Transformer", "self-attention", "Transformers"])
    }

    @Test func showsTheBestPartOfALongPage() {
        let filler = String(repeating: "lorem ipsum dolor sit amet ", count: 60)
        let result = snippet("alpha " + filler + "here alpha meets beta again " + filler, "beta alpha")
        #expect(result?.marked == ["alpha", "beta"])
        #expect(result?.text.hasPrefix("…") == true && result?.text.hasSuffix("…") == true)
        #expect((result?.text.count ?? 0) < 260)
    }

    @Test func worksInEveryScript() {
        #expect(snippet("우리는 인공신경망을 사용한다", "신경망")?.marked == ["신경망"])
        #expect(snippet("우리는 인공신경망을 사용한다", "신겨")?.marked == ["신경"])
        #expect(snippet("我们使用神经\n网络模型", "神经网络")?.marked == ["神经 网络"])
        #expect(snippet("機械学習による", "学習")?.marked == ["学習"])
        #expect(snippet("the Schrödinger equation", "schrodinger")?.marked == ["Schrödinger"])
        #expect(snippet("use atten- tion here", "attention")?.marked == ["atten- tion"])
        #expect(snippet("nothing", "else") == nil)
    }
}
