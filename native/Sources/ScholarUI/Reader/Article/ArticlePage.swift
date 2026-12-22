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

    private static let style = highlightStyle + #"""
        :root { color-scheme: light dark; --size: 1; --thread: 55%; }
        @media (prefers-color-scheme: dark) { :root { --thread: 35%; } }
        * { box-sizing: border-box; }
        html { background: -apple-system-text-background; }
        body { margin: 0; position: relative; color: -apple-system-label; font: calc(17px * var(--size))/1.6 ui-serif, "New York", serif; overflow-wrap: break-word; }
        main { max-width: 760px; margin: 0 auto; padding: 48px 40px 80px; min-height: 100vh; }
        @media (max-width: 560px) { main { padding: 24px 24px 48px; } }
        h1, h2, h3, h4, h5, h6 { margin: 1.5em 0 .5em; line-height: 1.25; font-weight: 600; }
        h1 { font-size: 2em; } h2 { font-size: 1.4em; } h3 { font-size: 1.17em; } h4 { font-size: 1.05em; } h5, h6 { font-size: 1em; }
        h6 { color: -apple-system-secondary-label; }
        main > :first-child, main > div > :first-child { margin-top: 0; }
        p { margin: .75em 0; }
        a { color: light-dark(#2B57C9, #8AABFF); text-decoration-thickness: 1px; text-underline-offset: 2px; }
        ul, ol { padding-left: 1.6em; margin: .75em 0; }
        li { margin-bottom: .25em; }
        li > p { margin: .25em 0; }
        li.done { list-style-type: "\2611\00a0\00a0"; } li.todo { list-style-type: "\2610\00a0\00a0"; }
        blockquote { margin: 1em 0; padding-left: 1em; border-left: 3px solid -apple-system-tertiary-label; color: -apple-system-secondary-label; }
        pre, code, kbd, samp { font-family: ui-monospace, monospace; font-size: .9em; }
        code { background: -apple-system-quaternary-label; padding: .1em .3em; border-radius: 3px; }
        pre { background: color-mix(in srgb, -apple-system-label 6%, transparent); padding: 1em; border-radius: 6px; overflow-x: auto; margin: 1em 0; line-height: 1.5; tab-size: 4; }
        pre code { background: none; padding: 0; font-size: 1em; }
        pre.plain { font: inherit; background: none; padding: 0; margin: 0; border-radius: 0; white-space: pre-wrap; overflow: visible; tab-size: 8; }
        img { max-width: 100%; height: auto; border-radius: 4px; }
        figure { margin: 1.5em 0; }
        figcaption, caption, table { font-family: -apple-system, system-ui, sans-serif; }
        figcaption, caption { font-size: .8125em; color: -apple-system-secondary-label; text-align: center; margin-top: .5em; }
        table { display: block; width: max-content; max-width: 100%; overflow-x: auto; border-collapse: collapse; margin: 1em 0; font-size: .95em; line-height: 1.45; }
        th, td { padding: 8px 12px; border-bottom: 1px solid -apple-system-separator; text-align: left; vertical-align: top; }
        th { font-weight: 600; border-bottom: 1.5px solid -apple-system-secondary-label; }
        .center { text-align: center; } .right { text-align: right; }
        hr { border: none; border-top: 1px solid -apple-system-separator; margin: 1.5em 0; }
        math[display=block] { overflow-x: auto; overflow-y: hidden; }
        .math .box { display: inline-block; position: relative; }
        .math .ink { position: absolute; left: 0; background: currentColor; mask-size: 100% 100%; }
        .math.display { display: block; text-align: center; overflow-x: auto; overflow-y: hidden; margin: .6em 0; padding: .4em 0; }
        .math[data-selected] .box { background: Highlight; }
        header.source { margin-bottom: 2em; }
        header.source h1 { margin: 0 0 .4em; line-height: 1.2; }
        header.source p, header.source a { font-family: -apple-system, system-ui, sans-serif; }
        header.source p { margin: 0 0 .35em; font-size: .875em; color: -apple-system-secondary-label; }
        header.source a { font-size: .8125em; }
        #notes i { position: absolute; width: 9px; height: 9px; border-radius: 50%; background: -apple-system-orange; border: 1.5px solid -apple-system-text-background; cursor: pointer; }
        """#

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
