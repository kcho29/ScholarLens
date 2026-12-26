import AppKit

/// Generates the CSS variables and base layout for web articles, Markdown, HTML and plain text from Astryx Stone tokens,
/// keeping the reader's web canvas synchronized with Light and Dark mode.
enum ArticleTheme {
    static let baseCSS: String = {
        func hex(_ color: NSColor) -> String {
            let srgb = color.usingColorSpace(.sRGB) ?? color
            let r = Int((srgb.redComponent * 255).rounded())
            let g = Int((srgb.greenComponent * 255).rounded())
            let b = Int((srgb.blueComponent * 255).rounded())
            let a = Int((srgb.alphaComponent * 255).rounded())
            // Some tokens, such as the dark border, are faint only through their alpha.
            return String(format: "#%02X%02X%02X", r, g, b) + (a < 255 ? String(format: "%02X", a) : "")
        }
        func pair(_ token: NSColor.Token) -> String {
            "light-dark(\(hex(.fixed(token, isDark: false))), \(hex(.fixed(token, isDark: true))))"
        }

        let surface = pair(\.backgroundSurface)
        let panel = "light-dark(\(hex(.fixed(\.backgroundBody, isDark: false))), \(hex(.fixed(\.backgroundCard, isDark: true))))"
        let ink = pair(\.textPrimary)
        let muted = pair(\.textSecondary)
        let border = pair(\.border)
        let borderStrong = pair(\.borderControl)
        let link = "light-dark(\(hex(.fixed(\.info, isDark: false))), \(hex(.fixed(\.info, isDark: true))))"
        let noteDot = pair(\.textWarning)
        let radiusInner = Int(Radius.inner.rounded())
        let radiusControl = Int(Radius.control.rounded())

        return """
        :root {
            color-scheme: light dark;
            --size: 1;
            --thread: 55%;
            --surface: \(surface);
            --panel: \(panel);
            --ink: \(ink);
            --muted: \(muted);
            --border: \(border);
            --border-strong: \(borderStrong);
            --link: \(link);
            --note-dot: \(noteDot);
            --radius-inner: \(radiusInner)px;
            --radius-control: \(radiusControl)px;
        }
        @media (prefers-color-scheme: dark) { :root { --thread: 35%; } }
        * { box-sizing: border-box; }
        html { background: var(--surface); }
        body {
            margin: 0;
            position: relative;
            color: var(--ink);
            font: calc(17px * var(--size))/1.6 "New York", "Iowan Old Style", Georgia, ui-serif, serif;
            -webkit-font-smoothing: antialiased;
            overflow-wrap: break-word;
        }
        main { max-width: 760px; margin: 0 auto; padding: 48px 40px 88px; min-height: 100vh; }
        @media (max-width: 560px) { main { padding: 28px 22px 56px; } }
        h1, h2, h3, h4, h5, h6 {
            font-family: "Montserrat", "Figtree", -apple-system, system-ui, sans-serif;
            margin: 1.6em 0 .55em;
            line-height: 1.24;
            font-weight: 600;
            letter-spacing: -0.015em;
            color: var(--ink);
        }
        h1 { font-size: 1.9em; font-weight: 700; }
        h2 { font-size: 1.38em; }
        h3 { font-size: 1.16em; }
        h4 { font-size: 1.04em; }
        h5, h6 { font-size: .96em; }
        h6 { color: var(--muted); }
        main > :first-child, main > div > :first-child { margin-top: 0; }
        p { margin: .85em 0; }
        a {
            color: var(--link);
            text-decoration-thickness: 1px;
            text-underline-offset: 3px;
            text-decoration-color: color-mix(in srgb, var(--link) 45%, transparent);
        }
        a:hover { text-decoration-color: var(--link); }
        ul, ol { padding-left: 1.6em; margin: .8em 0; }
        li { margin-bottom: .3em; }
        li > p { margin: .25em 0; }
        li.done { list-style-type: "\\2611\\00a0\\00a0"; }
        li.todo { list-style-type: "\\2610\\00a0\\00a0"; }
        blockquote {
            margin: 1.25em 0;
            padding: .75em 1.15em;
            border-left: 3px solid var(--border-strong);
            background: var(--panel);
            border-radius: 0 var(--radius-control) var(--radius-control) 0;
            color: var(--muted);
        }
        blockquote > :first-child { margin-top: 0; }
        blockquote > :last-child { margin-bottom: 0; }
        pre, code, kbd, samp { font-family: ui-monospace, "SF Mono", Menlo, monospace; font-size: .88em; }
        code {
            background: var(--panel);
            border: 1px solid var(--border);
            padding: .1em .35em;
            border-radius: var(--radius-inner);
        }
        pre {
            background: var(--panel);
            border: 1px solid var(--border);
            padding: 1em 1.15em;
            border-radius: var(--radius-control);
            overflow-x: auto;
            margin: 1.15em 0;
            line-height: 1.55;
            tab-size: 4;
        }
        pre code { background: none; border: none; padding: 0; font-size: 1em; }
        pre.plain {
            font: inherit;
            background: none;
            border: none;
            padding: 0;
            margin: 0;
            border-radius: 0;
            white-space: pre-wrap;
            overflow: visible;
            tab-size: 8;
        }
        img { max-width: 100%; height: auto; border-radius: var(--radius-control); border: 1px solid var(--border); }
        figure { margin: 1.6em 0; }
        figcaption, caption, table { font-family: "Figtree", -apple-system, system-ui, sans-serif; }
        figcaption, caption { font-size: .82em; color: var(--muted); text-align: center; margin-top: .55em; }
        table {
            display: block;
            width: max-content;
            max-width: 100%;
            overflow-x: auto;
            border-collapse: collapse;
            margin: 1.25em 0;
            font-size: .92em;
            line-height: 1.48;
            border: 1px solid var(--border);
            border-radius: var(--radius-control);
        }
        th, td { padding: 9px 13px; border-bottom: 1px solid var(--border); text-align: left; vertical-align: top; }
        th { font-weight: 600; background: var(--panel); border-bottom: 1.5px solid var(--border-strong); }
        tr:last-child td { border-bottom: none; }
        .center { text-align: center; }
        .right { text-align: right; }
        hr { border: none; border-top: 1px solid var(--border); margin: 1.75em 0; }
        math[display=block] { overflow-x: auto; overflow-y: hidden; }
        .math .box { display: inline-block; position: relative; }
        .math .ink { position: absolute; left: 0; background: currentColor; mask-size: 100% 100%; }
        .math.display { display: block; text-align: center; overflow-x: auto; overflow-y: hidden; margin: .6em 0; padding: .4em 0; }
        .math[data-selected] .box { background: Highlight; }
        header.source {
            margin-bottom: 2.2em;
            padding-bottom: 1.25em;
            border-bottom: 1px solid var(--border);
        }
        header.source h1 { margin: 0 0 .45em; line-height: 1.18; }
        header.source p, header.source a { font-family: "Figtree", -apple-system, system-ui, sans-serif; }
        header.source p { margin: 0 0 .4em; font-size: .88em; color: var(--muted); }
        header.source a { font-size: .82em; font-weight: 500; }
        header.source hr { display: none; }
        #notes i {
            position: absolute;
            width: 9px;
            height: 9px;
            border-radius: 50%;
            background: var(--note-dot);
            border: 1.5px solid var(--surface);
            cursor: pointer;
        }
        """
    }()
}
