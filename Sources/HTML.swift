import Foundation
import AppKit
import JavaScriptCore

enum Theme: String {
    case auto, dark, light
}

struct Palette {
    var background: String
    var foreground: String
    var muted: String
    var border: String
    var codeBackground: String
    var accent: String
    var accentDim: String
    var headingRule: String
    var keyword: String
    var string: String
    var comment: String
    var number: String
    var function: String
    var type: String

    static func make(theme: Theme, colors: TermColors) -> Palette {
        var bg = colors.background.usingColorSpace(.sRGB) ?? colors.background
        var fg = colors.foreground.usingColorSpace(.sRGB) ?? colors.foreground

        switch theme {
        case .light:
            bg = NSColor(srgbRed: 0.988, green: 0.988, blue: 0.976, alpha: 1)
            fg = NSColor(srgbRed: 0.11, green: 0.11, blue: 0.13, alpha: 1)
        case .dark:
            bg = NSColor(srgbRed: 0.06, green: 0.06, blue: 0.08, alpha: 1)
            fg = NSColor(srgbRed: 0.91, green: 0.90, blue: 0.93, alpha: 1)
        case .auto:
            break
        }

        let luminance = 0.2126 * bg.redComponent + 0.7152 * bg.greenComponent + 0.0722 * bg.blueComponent
        let isDark = luminance < 0.5

        func hex(_ color: NSColor) -> String {
            let c = color.usingColorSpace(.sRGB) ?? color
            return String(format: "#%02x%02x%02x",
                          Int((c.redComponent * 255).rounded()),
                          Int((c.greenComponent * 255).rounded()),
                          Int((c.blueComponent * 255).rounded()))
        }

        func mix(_ color: NSColor, _ other: NSColor, _ amount: CGFloat) -> NSColor {
            NSColor(srgbRed: color.redComponent + (other.redComponent - color.redComponent) * amount,
                    green: color.greenComponent + (other.greenComponent - color.greenComponent) * amount,
                    blue: color.blueComponent + (other.blueComponent - color.blueComponent) * amount,
                    alpha: 1)
        }

        if isDark {
            return Palette(
                background: hex(bg),
                foreground: hex(fg),
                muted: hex(mix(bg, fg, 0.62)),
                border: hex(mix(bg, fg, 0.16)),
                codeBackground: hex(mix(bg, fg, 0.07)),
                accent: "#7aa2f7",
                accentDim: "#3d59a1",
                headingRule: hex(mix(bg, fg, 0.12)),
                keyword: "#bb9af7",
                string: "#9ece6a",
                comment: hex(mix(bg, fg, 0.45)),
                number: "#ff9e64",
                function: "#7dcfff",
                type: "#2ac3de"
            )
        } else {
            return Palette(
                background: hex(bg),
                foreground: hex(fg),
                muted: hex(mix(bg, fg, 0.62)),
                border: hex(mix(bg, fg, 0.16)),
                codeBackground: hex(mix(bg, fg, 0.055)),
                accent: "#2f6fd0",
                accentDim: "#8ab4f8",
                headingRule: hex(mix(bg, fg, 0.12)),
                keyword: "#8250df",
                string: "#1a7f37",
                comment: hex(mix(bg, fg, 0.5)),
                number: "#b35c00",
                function: "#0550ae",
                type: "#0f6f7a"
            )
        }
    }
}

enum Markdown {
    /// Convert Markdown to HTML with marked, running inside JavaScriptCore so
    /// the parser runs locally using the SwiftPM resource bundle.
    static func toHTML(_ markdown: String) -> String {
        let context = JSContext()!
        context.exceptionHandler = { _, exception in
            FileHandle.standardError.write(Data("marked: \(exception?.toString() ?? "unknown error")\n".utf8))
        }
        context.evaluateScript(Assets.markedJS)
        context.setObject(markdown, forKeyedSubscript: "MD" as NSString)
        context.evaluateScript("marked.setOptions({gfm: true, breaks: false, pedantic: false});")
        guard let result = context.evaluateScript("marked.parse(MD)")?.toString() else {
            return "<pre>\(escape(markdown))</pre>"
        }
        return result
    }

    /// Turn local `<img src="...">` references into data URIs. WebKit will not
    /// read sibling files from `loadHTMLString`, and inlining keeps the render
    /// self-contained.
    static func inlineImages(_ html: String, baseURL: URL?) -> String {
        guard let baseURL else { return html }
        let pattern = #"(<img\b[^>]*?\bsrc=")([^"]+)(")"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return html }

        var result = html
        let matches = regex.matches(in: result, range: NSRange(result.startIndex..., in: result))
        for match in matches.reversed() {
            guard match.numberOfRanges == 4,
                  let srcRange = Range(match.range(at: 2), in: result),
                  let fullRange = Range(match.range(at: 0), in: result)
            else { continue }

            let source = String(result[srcRange])
            if source.hasPrefix("http://") || source.hasPrefix("https://")
                || source.hasPrefix("data:") || source.hasPrefix("//") { continue }

            let decoded = source.removingPercentEncoding ?? source
            let fileURL = URL(fileURLWithPath: decoded, relativeTo: baseURL).standardizedFileURL
            guard let data = try? Data(contentsOf: fileURL) else { continue }

            let mime: String
            switch fileURL.pathExtension.lowercased() {
            case "png": mime = "image/png"
            case "jpg", "jpeg": mime = "image/jpeg"
            case "gif": mime = "image/gif"
            case "webp": mime = "image/webp"
            case "svg": mime = "image/svg+xml"
            case "bmp": mime = "image/bmp"
            case "tif", "tiff": mime = "image/tiff"
            case "avif": mime = "image/avif"
            case "heic": mime = "image/heic"
            default: continue
            }

            let replacement = "<img src=\"data:\(mime);base64,\(data.base64EncodedString())\""
            result.replaceSubrange(fullRange, with: replacement)
        }
        return result
    }

    /// Drop a leading YAML front matter block, which is metadata rather than prose.
    static func stripFrontMatter(_ markdown: String) -> String {
        let lines = markdown.components(separatedBy: "\n")
        guard let first = lines.first, first.trimmingCharacters(in: .whitespaces) == "---" else { return markdown }
        for index in 1..<lines.count {
            let line = lines[index].trimmingCharacters(in: .whitespaces)
            if line == "---" || line == "..." {
                return lines[(index + 1)...].joined(separator: "\n")
            }
        }
        return markdown
    }

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}

enum HTMLPage {
    static func build(html: String, palette: Palette, size: TermSize, scale: Double) -> String {
        let cellH = Double(size.cellH)
        let base = (cellH * 0.82 * scale).rounded()
        let leading = (cellH * 1.1 * scale).rounded()
        let padX = max(8.0, Double(size.cellW) * 2.0)
        let padY = (cellH * 0.55).rounded()
        let gap = (cellH * 0.62).rounded()

        return """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8">
        <style>
        :root {
          --bg: \(palette.background);
          --fg: \(palette.foreground);
          --muted: \(palette.muted);
          --border: \(palette.border);
          --code-bg: \(palette.codeBackground);
          --accent: \(palette.accent);
          --accent-dim: \(palette.accentDim);
          --rule: \(palette.headingRule);
          --tok-kw: \(palette.keyword);
          --tok-str: \(palette.string);
          --tok-com: \(palette.comment);
          --tok-num: \(palette.number);
          --tok-fn: \(palette.function);
          --tok-type: \(palette.type);
        }
        * { box-sizing: border-box; }
        html { background: var(--bg); }
        html, body { margin: 0; padding: 0; }
        body {
          background: var(--bg);
          color: var(--fg);
          font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "Helvetica Neue", sans-serif;
          font-size: \(Int(base))px;
          line-height: \(Int(leading))px;
          -webkit-font-smoothing: antialiased;
          text-rendering: optimizeLegibility;
          padding: \(Int(padY))px \(Int(padX))px \(Int(padY * 1.4))px;
          overflow-wrap: break-word;
        }
        ::-webkit-scrollbar { display: none; }
        article > *:first-child { margin-top: 0 !important; }
        p, ul, ol, pre, blockquote, table, dl, .mermaid { margin: 0 0 \(Int(gap))px; }
        h1, h2, h3, h4, h5, h6 {
          font-weight: 700;
          line-height: 1.22;
          margin: 1.15em 0 0.42em;
          letter-spacing: -0.012em;
        }
        h1 { font-size: 2.0em; }
        h2 { font-size: 1.55em; padding-bottom: 0.22em; border-bottom: 1px solid var(--rule); }
        h3 { font-size: 1.28em; }
        h4 { font-size: 1.1em; }
        h5 { font-size: 1.0em; }
        h6 { font-size: 0.92em; color: var(--muted); text-transform: uppercase; letter-spacing: 0.06em; }
        a { color: var(--accent); text-decoration: none; }
        strong { font-weight: 700; }
        em { font-style: italic; }
        del { color: var(--muted); }
        hr { border: none; border-top: 1px solid var(--border); margin: 1.3em 0; }
        ul, ol { padding-left: 1.7em; }
        li { margin: 0.12em 0; }
        li > p { margin: 0.18em 0; }
        li::marker { color: var(--muted); }
        li.task-list-item { list-style: none; margin-left: -1.35em; }
        li.task-list-item input[type="checkbox"] {
          -webkit-appearance: none; appearance: none;
          width: 1.02em; height: 1.02em;
          border: 1.5px solid var(--muted);
          border-radius: 0.25em;
          background-color: transparent;
          margin: 0 0.5em 0 0;
          vertical-align: -0.12em;
          display: inline-block;
        }
        li.task-list-item input[type="checkbox"]:checked {
          background-color: var(--accent);
          border-color: var(--accent);
          background-image: url("data:image/svg+xml;utf8,<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 16 16'><path d='M3.5 8.5l3 3 6-7' fill='none' stroke='%23ffffff' stroke-width='2.2' stroke-linecap='round' stroke-linejoin='round'/></svg>");
          background-size: 78%;
          background-position: center;
          background-repeat: no-repeat;
        }
        blockquote {
          margin-left: 0;
          padding: 0.1em 0 0.1em \(Int(cellH * 0.7))px;
          border-left: 3px solid var(--accent-dim);
          color: var(--muted);
        }
        blockquote > *:last-child { margin-bottom: 0; }
        code, pre, kbd, samp {
          font-family: "SF Mono", ui-monospace, "Menlo", "Monaco", monospace;
        }
        code {
          font-size: 0.86em;
          background: var(--code-bg);
          padding: 0.12em 0.36em;
          border-radius: 5px;
        }
        pre {
          background: var(--code-bg);
          border: 1px solid var(--border);
          border-radius: 8px;
          padding: \(Int(cellH * 0.5))px \(Int(cellH * 0.62))px;
          overflow: hidden;
        }
        pre code {
          display: block;
          background: none;
          padding: 0;
          border-radius: 0;
          font-size: 0.84em;
          line-height: 1.5;
          white-space: pre-wrap;
          overflow-wrap: anywhere;
        }
        .tok-kw { color: var(--tok-kw); }
        .tok-str { color: var(--tok-str); }
        .tok-com { color: var(--tok-com); font-style: italic; }
        .tok-num { color: var(--tok-num); }
        .tok-fn { color: var(--tok-fn); }
        .tok-type { color: var(--tok-type); }
        table {
          border-collapse: collapse;
          max-width: 100%;
          font-size: 0.94em;
        }
        th, td {
          border: 1px solid var(--border);
          padding: \(Int(cellH * 0.26))px \(Int(cellH * 0.5))px;
          text-align: left;
          vertical-align: top;
        }
        th { background: var(--code-bg); font-weight: 650; }
        tbody tr:nth-child(2n) { background: color-mix(in srgb, var(--code-bg) 55%, transparent); }
        img { max-width: 100%; height: auto; border-radius: 8px; }
        kbd {
          font-size: 0.82em;
          border: 1px solid var(--border);
          border-bottom-width: 2px;
          border-radius: 5px;
          padding: 0.1em 0.42em;
          background: var(--code-bg);
        }
        sup, sub { line-height: 0; }
        </style>
        </head>
        <body>
        <article>
        \(html)
        </article>
        <script>
        \(Assets.highlightJS)
        </script>
        </body>
        </html>
        """
    }
}
