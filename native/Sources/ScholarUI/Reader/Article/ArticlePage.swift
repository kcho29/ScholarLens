import Foundation

/// The empty page that documents are shown in. Page scripts are off and the policy blocks everything except this
/// style and, for formats whose pictures the web app loads, pictures.
enum ArticlePage {
    static func shell(loadsPictures: Bool) -> String {
        let nonce = UUID().uuidString
        return """
            <!DOCTYPE html><html><head><meta charset="utf-8">
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'nonce-\(nonce)'; img-src data:\(loadsPictures ? " https: http:" : ""); base-uri 'none'; form-action 'none'">
            <meta name="referrer" content="no-referrer"><style nonce="\(nonce)">\(style)</style></head>
            <body><main id="article"></main><div id="notes" aria-hidden="true"></div></body></html>
            """
    }

    private static let style = highlightStyle + ArticleTheme.baseCSS

    /// Drawn with the browser's own highlighting, which leaves the document's elements alone. Text on the stronger
    /// colours is black in both appearances.
    private static let highlightStyle: String = {
        func rule(_ name: String, _ color: String, solid: Bool) -> String {
            let look = "background-color: \(color);\(solid ? " color: black;" : "")"
            let formulas = ["mark", "find", "picked"].map { ".math[data-\($0)=\(name)] .box" }.joined(separator: ", ")
            return "::highlight(\(name)) { \(look) } \(formulas) { \(look) }\n"
        }
        let colors = [
            ("yellow", "255 235 59", "255 215 0"), ("green", "129 199 132", "76 175 80"),
            ("blue", "100 181 246", "66 165 245"), ("pink", "244 143 177", "233 30 99"), ("thread", "255 215 150", "255 200 120"),
        ]
        return colors.map { name, plain, active in
            // The pale colour of threads needs more strength to be seen on white.
            rule(name, "rgb(\(plain) / \(name == "thread" ? "var(--thread)" : "40%"))", solid: false) + rule(name + "-active", "rgb(\(active) / 85%)", solid: true)
        }.joined()
            + rule("picked", "rgb(100 149 237 / 35%)", solid: false) + rule("found", "rgb(255 213 0 / 40%)", solid: false) + rule("current", "rgb(255 149 0 / 85%)", solid: true)
    }()
}
