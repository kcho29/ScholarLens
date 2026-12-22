import Foundation
import Testing
@testable import ScholarCore

struct TextDecoderTests {
    @Test(arguments: [
        ("Le café est très agréable à l’été", String.Encoding.windowsCP1252),
        ("Größe und Maß, schöne Grüße aus Köln", .isoLatin1),
        ("딥러닝 모델은 주의 메커니즘을 사용하여 문장을 번역한다.", TextDecoderTests.encoding(.EUC_KR)),
        ("注意力机制是深度学习中的一种方法，用于机器翻译。", TextDecoderTests.encoding(.GB_18030_2000)),
        ("注意機構は深層学習における手法であり、翻訳に使われる。", .shiftJIS),
        ("Plain notes without a mark", .utf16LittleEndian),
        ("Plain notes without a mark", .utf16BigEndian),
        ("Marked 模型", .utf16),
        ("naïve 😀", .utf8),
    ])
    func detects(text: String, encoding: String.Encoding) throws {
        #expect(TextDecoder.decode(try #require(text.data(using: encoding))) == text)
    }

    @Test func byteOrderMarksAreRemoved() {
        #expect(Array(TextDecoder.decode(Data([0xEF, 0xBB, 0xBF]) + Data("hi".utf8)).unicodeScalars) == Array("hi".unicodeScalars))
        #expect(TextDecoder.decode(Data([0xFF, 0xFE, 0x68, 0, 0x69, 0])) == "hi")
        #expect(TextDecoder.decode(Data()) == "")
    }

    @Test func aFileCutOffMidCharacterStaysUTF8() {
        #expect(TextDecoder.decode(Data("模型 注意力 텍스트 模型".utf8).dropLast()).hasPrefix("模型 注意力 텍스트 "))
    }

    @Test func htmlUsesItsDeclaredEncoding() throws {
        let html = #"<meta charset="euc-kr"><p>모델</p>"#
        #expect(HTMLText.visibleText(TextDecoder.decode(try #require(html.data(using: Self.encoding(.EUC_KR))), isHTML: true)) == "모델")
    }

    static func encoding(_ encoding: CFStringEncodings) -> String.Encoding {
        String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(encoding.rawValue)))
    }
}

struct HTMLTextTests {
    @Test(arguments: [
        ("<h1>Title</h1>\n<p>One\n  two&nbsp;three</p><p>Four</p>", "Title\n\nOne two\u{A0}three\n\nFour"),
        ("un<b>believ</b>able, <i>very</i> <u>so</u>", "unbelievable, very so"),
        ("a<br>b<br><br>c", "a\nb\n\nc"),
        ("<ul><li>x</li><li>y</li></ul>end", "x\ny\n\nend"),
        ("<table><tr><td>1</td><td>2</td></tr><tr><td>3</td></tr></table>", "1 2\n3"),
        ("<pre>def f():\n    return 1</pre>", "def f():\n    return 1"),
        ("&eacute;&hellip;&#x1F600;&lt;b&gt;&amp;", "é…😀<b>&"),
        ("<main><article><section>A</section><figure><figcaption>B</figcaption></figure></article></main>", "A\n\nB"),
        ("x<script>if (a<b) {}</script><style>s</style><!-- c --><template>t</template><noscript>n</noscript>y", "xy"),
        ("<p style='display: none'>no</p><div hidden><p>no</p></div><p style='color:red'>yes</p>", "yes"),
        ("<p>unclosed <b>tags<p>here</div></span>", "unclosed tags\n\nhere"),
        ("no markup at all", "no markup at all"),
        ("<x-widget>custom</x-widget> 模型 어텐션", "custom 模型 어텐션"),
        ("a\0b", "ab"), ("", ""), ("<script>only</script>", ""),
        ("<head><title>Hidden title</title></head><body>Body</body>", "Body"),
    ])
    func visibleText(html: String, expected: String) {
        #expect(HTMLText.visibleText(html) == expected)
    }

    @Test func deepNestingIsSafe() {
        let depth = 20_000
        let text = HTMLText.visibleText("<p>before</p>" + String(repeating: "<div>", count: depth) + "deep" + String(repeating: "</div>", count: depth))
        #expect(text == "before\n\ndeep")
    }
}

struct MarkdownTextTests {
    @Test(arguments: [
        ("# Title\n\nSome *very* **bold** `code`.\nSame line", "Title\n\nSome very bold code. Same line"),
        ("- one\n- two\n\n1. first\n2. second", "one\ntwo\n\nfirst\nsecond"),
        ("[link](https://a.b) and ![alt text](x.png)", "link and alt text"),
        ("```swift\nlet a = 1\n\nlet b = $2$ * 3\n```\nafter", "let a = 1\n\nlet b = $2$ * 3\n\nafter"),
        ("| A | B |\n|---|---|\n| 1 | 2 |\n| 3 | 4 |", "A | B\n1 | 2\n3 | 4"),
        ("Loss $L_a * x_b * y$ and\n\n$$\\sum_{i} \\{x_i\\}$$\n\n\\(a_1\\)", "Loss $L_a * x_b * y$ and\n\n$$\\sum_{i} \\{x_i\\}$$\n\n\\(a_1\\)"),
        ("costs $5 and *$10* today", "costs $5 and $10 today"),
        ("> quoted\n\nsnake_case_name 模型 😀", "quoted\n\nsnake_case_name 模型 😀"),
        ("a<br>b <b>c</b>", "ab c"), ("", ""), ("plain", "plain"),
    ])
    func visibleText(markdown: String, expected: String) {
        #expect(MarkdownText.visibleText(markdown) == expected)
    }
}
