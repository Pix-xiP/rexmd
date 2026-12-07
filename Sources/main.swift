import Foundation
import AppKit

// MARK: - Options

struct Options {
    var file: String?
    var width: Int?
    var theme: Theme = .auto
    var scale: Double = 1.0
    var outDir: String?
    var text = false
    var view = false
    var companion = false
    var copy = false
    var section: String?
    var code: Int?
    var verbose = false
    var showHelp = false
    var showVersion = false
    var maxPages = 400
}

let version = "1.0.0"

func printHelp() {
    print("""
    rexmd \(version) - render Markdown as crisp images inside Rex

    USAGE
      rexmd [options] [FILE]
      rexmd [options] -            (read Markdown from stdin)

    OPTIONS
      -w, --width COLS    Render at this many columns (default: the pane width)
      -s, --scale N       Scale text by N, e.g. 1.1 for slightly larger type
      -t, --theme NAME    auto (default), dark, or light
      -o, --out DIR       Write page-001.png, page-002.png, ... into DIR
          --text          Print the document as plain text instead of images
          --view          In-pane pager: t toggles rendered/text; n/p page; q quit
          --companion     Open a selectable text snapshot in a Rex split
          --copy          Copy text to the macOS clipboard instead of displaying
          --section TITLE Select one exact heading and its section (--copy/--text)
          --code N        Select code block N, numbered from 1 (--copy/--text)
          --max-pages N   Stop after N pages (default 400)
      -v, --verbose       Report what is happening on stderr
      -V, --version       Print the version
      -h, --help          Print this help

    EXAMPLES
      rexmd README.md
      rexmd --theme light --width 100 docs/guide.md
      rexmd -o /tmp/pages README.md
      cat notes.md | rexmd

    Rex draws the pages with the Kitty graphics protocol, so headings, italics,
    tables and code all keep their real typography and the document scrolls in
    the terminal's own scrollback.
    """)
}

func parseArguments() -> Options {
    var options = Options()
    let arguments = Array(CommandLine.arguments.dropFirst())
    var index = 0

    func value(_ name: String) -> String {
        index += 1
        guard index < arguments.count else {
            FileHandle.standardError.write(Data("rexmd: \(name) needs a value\n".utf8))
            exit(2)
        }
        return arguments[index]
    }

    while index < arguments.count {
        let argument = arguments[index]
        switch argument {
        case "-h", "--help":
            options.showHelp = true
        case "-V", "--version":
            options.showVersion = true
        case "-w", "--width":
            guard let width = Int(value(argument)), width > 10 else {
                FileHandle.standardError.write(Data("rexmd: --width needs a number above 10\n".utf8))
                exit(2)
            }
            options.width = width
        case "-s", "--scale":
            guard let scale = Double(value(argument)), scale > 0.3, scale < 4 else {
                FileHandle.standardError.write(Data("rexmd: --scale needs a number between 0.3 and 4\n".utf8))
                exit(2)
            }
            options.scale = scale
        case "-t", "--theme":
            let name = value(argument)
            guard let theme = Theme(rawValue: name) else {
                FileHandle.standardError.write(Data("rexmd: --theme must be auto, dark or light\n".utf8))
                exit(2)
            }
            options.theme = theme
        case "-o", "--out":
            options.outDir = value(argument)
        case "--text":
            options.text = true
        case "--view":
            options.view = true
        case "--companion":
            options.companion = true
        case "--copy":
            options.copy = true
        case "--section":
            options.section = value(argument)
        case "--code":
            guard let number = Int(value(argument)), number > 0 else {
                log("--code needs a positive block number")
                exit(2)
            }
            options.code = number
        case "--max-pages":
            guard let pages = Int(value(argument)), pages > 0 else {
                FileHandle.standardError.write(Data("rexmd: --max-pages needs a positive number\n".utf8))
                exit(2)
            }
            options.maxPages = pages
        case "-v", "--verbose":
            options.verbose = true
        default:
            if argument.hasPrefix("-"), argument != "-" {
                FileHandle.standardError.write(Data("rexmd: unknown option \(argument)\n".utf8))
                exit(2)
            }
            if options.file != nil {
                FileHandle.standardError.write(Data("rexmd: only one file may be given\n".utf8))
                exit(2)
            }
            options.file = argument
        }
        index += 1
    }

    return options
}

func log(_ message: String) {
    FileHandle.standardError.write(Data("rexmd: \(message)\n".utf8))
}

// MARK: - Input

func readMarkdown(_ options: Options) -> (text: String, baseURL: URL?) {
    if let path = options.file, path != "-" {
        let expanded = (path as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded)
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            log("cannot read \(path)")
            exit(1)
        }
        return (text, url.deletingLastPathComponent())
    }

    let data = FileHandle.standardInput.readDataToEndOfFile()
    let text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
    let base = FileManager.default.currentDirectoryPath
    return (text, URL(fileURLWithPath: base, isDirectory: true))
}

// MARK: - Main

var options = parseArguments()
if options.showHelp { printHelp(); exit(0) }
if options.showVersion { print("rexmd \(version)"); exit(0) }
if options.copy && (options.text || options.view || options.companion || options.outDir != nil) {
    log("--copy cannot be combined with --text, --view, --companion or --out")
    exit(2)
}
if (options.section != nil || options.code != nil) && !(options.copy || options.text) {
    log("--section and --code require --copy or --text")
    exit(2)
}
if options.section != nil && options.code != nil {
    log("choose either --section or --code")
    exit(2)
}
if options.companion {
    guard ProcessInfo.processInfo.environment["REX_SESSION"] != nil,
          ProcessInfo.processInfo.environment["REX_BLOCK"] != nil else {
        log("--companion must run inside a Rex pane")
        exit(1)
    }
    if options.text || options.outDir != nil {
        log("--companion cannot be combined with --text or --out")
        exit(2)
    }
}
if options.view && (options.text || options.outDir != nil) {
    log("--view cannot be combined with --text or --out")
    exit(2)
}
if options.view && isatty(STDOUT_FILENO) != 1 {
    log("--view requires a terminal")
    exit(1)
}

/// Return true only when the user requests another render.
func render(_ requested: Options, input: (text: String, baseURL: URL?)) -> Bool {
    var options = requested
    var markdown = Markdown.stripFrontMatter(input.text)

    if markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        if options.file != nil || options.text {
            log("nothing to render")
            return false
        }
        markdown = "*(empty document)*"
    }

    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)

    let size = Terminal.detectSize()
    // Rex's default companion split gets half the columns, minus its divider.
    let availableColumns = options.companion ? max(11, (size.cols - 1) / 2) : size.cols
    let renderWidth = min(options.width ?? availableColumns, availableColumns)
    let renderHeight = options.view ? max(1, size.rows - 2) : size.rows

    if options.verbose {
        log("terminal \(size.cols)x\(size.rows), cell \(size.cellW)x\(size.cellH)px, rendering \(renderWidth) columns")
    }

    let probe = options.text || options.copy || options.outDir != nil
        ? Terminal.Probe(colors: .darkDefault, kittyGraphics: false)
        : Terminal.probe(fallback: .darkDefault)
    if options.view && !probe.kittyGraphics {
        log("--view requires Kitty graphics support")
        exit(1)
    }
    let colors = probe.colors
    let palette = Palette.make(theme: options.theme, colors: colors)

    if !options.text, !options.copy, options.outDir == nil {
        guard isatty(STDOUT_FILENO) == 1 else {
            log("stdout is not a terminal; use --out DIR or --text")
            exit(1)
        }
        if !probe.kittyGraphics {
            log("this terminal does not support the Kitty graphics protocol; printing plain text")
            options.text = true
        }
    }

    let documentHTML = Markdown.inlineImages(Markdown.toHTML(markdown), baseURL: input.baseURL)
    let html = HTMLPage.build(html: documentHTML,
                              palette: palette,
                              size: TermSize(cols: renderWidth, rows: renderHeight, cellW: size.cellW, cellH: size.cellH),
                              scale: options.scale)
    let pixelWidth = renderWidth * size.cellW
    let pixelHeight = renderHeight * size.cellH
    let interactive = !options.text && !options.copy && options.outDir == nil
    if interactive {
        Terminal.setProgramStatus("working", message: "Rendering Markdown")
    }

    let renderer = Renderer(viewWidth: pixelWidth,
                            viewHeight: pixelHeight,
                            background: colors.background,
                            attachToWindow: true)
    guard renderer.load(html: html, baseURL: input.baseURL) else {
        log("WebKit could not load the document")
        if interactive { Terminal.setProgramStatus("failed", message: "WebKit could not load the document") }
        exit(1)
    }

    if options.text || options.copy {
        guard let text = renderer.selectedText(section: options.section, code: options.code) else {
            log("selection not found or heading is ambiguous; use an exact, unique heading or a valid code block number")
            exit(1)
        }
        if options.copy {
            let clipboard = NSPasteboard.general
            clipboard.clearContents()
            guard clipboard.setString(text, forType: .string) else {
                log("could not write to the clipboard")
                exit(1)
            }
            log("copied to clipboard")
        } else {
            print(text)
        }
        return false
    }
    if options.companion {
        Companion.open(text: renderer.plainText())
    }

    if options.verbose {
        log("view: \(renderer.viewGeometry)")
        log("metrics: \(renderer.debugMetrics())")
    }

    let contentHeight = renderer.contentHeight()
    guard contentHeight > 0 else {
        log("the document rendered with no height")
        if interactive { Terminal.setProgramStatus("failed", message: "Empty document") }
        exit(1)
    }
    if options.verbose {
        log("document is \(pixelWidth)x\(contentHeight)px, \(Int(ceil(Double(contentHeight) / Double(pixelHeight)))) page(s)")
    }

    let pages = Pagination.pages(contentHeight: contentHeight, viewport: pixelHeight,
                                 blocks: renderer.blockRects(), lines: renderer.lineRects(),
                                 limit: options.maxPages)
    if let last = pages.last, last.end < contentHeight {
        log("document truncated at \(options.maxPages) pages; increase --max-pages to see the rest")
    }
    if options.verbose {
        log("pages: " + pages.map { "[\($0.start)..<\($0.end)]" }.joined(separator: " "))
    }

    var pageNumber = 0
    var outDirectory: URL?
    let viewerDirectory = options.view
        ? FileManager.default.temporaryDirectory.appendingPathComponent("rexmd-\(UUID().uuidString)")
        : nil
    if let viewerDirectory { options.outDir = viewerDirectory.path }
    defer {
        if let viewerDirectory { try? FileManager.default.removeItem(at: viewerDirectory) }
    }

    if let outDir = options.outDir {
        let url = URL(fileURLWithPath: (outDir as NSString).expandingTildeInPath, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        } catch {
            log("cannot create \(outDir): \(error.localizedDescription)")
            exit(1)
        }
        outDirectory = url
    }

    let baseImageID = UInt32.random(in: 1_000_000...2_000_000_000)
    for page in pages {
        let visibleHeight = page.end - page.start
        let pageRows = max(1, Int(ceil(Double(visibleHeight) / Double(size.cellH))))
        let pagePixelHeight = pageRows * size.cellH

        let png: Data?
        if contentHeight > pixelHeight, page.start + pixelHeight > contentHeight {
            // The browser cannot scroll past the end; keep the viewport bottom.
            png = renderer.snapshotCropBottom(scrollY: contentHeight - pixelHeight,
                                              width: pixelWidth,
                                              height: pagePixelHeight,
                                              visibleHeight: visibleHeight)
        } else {
            png = renderer.snapshotCropTop(scrollY: page.start,
                                           width: pixelWidth,
                                           height: pagePixelHeight,
                                           visibleHeight: visibleHeight)
        }
        guard let png else {
            log("page \(pageNumber + 1) failed to render")
            if interactive { Terminal.setProgramStatus("failed", message: "A page failed to render") }
            exit(1)
        }

        if let directory = outDirectory {
            let name = String(format: "page-%03d.png", pageNumber + 1)
            do {
                try png.write(to: directory.appendingPathComponent(name))
            } catch {
                log("cannot write \(name): \(error.localizedDescription)")
                if interactive { Terminal.setProgramStatus("failed", message: "Cannot write page") }
                exit(1)
            }
        } else {
            Terminal.emitKittyImage(png,
                                    cols: renderWidth,
                                    rows: pageRows,
                                    imageID: baseImageID &+ UInt32(pageNumber))
        }
        pageNumber += 1
    }

    if outDirectory != nil, options.verbose {
        log("wrote \(pageNumber) page(s)")
    }
    if pageNumber > 0, outDirectory == nil {
        FileHandle.standardOutput.write(Data("\r\n".utf8))
    }

    if interactive { Terminal.setProgramStatus("finished") }
    if let viewerDirectory {
        return Viewer.run(directory: viewerDirectory, text: renderer.plainText(),
                          cols: renderWidth, rows: size.rows, cellHeight: size.cellH)
    }
    return false
}

// Keep piped Markdown in memory; file-backed documents are re-read on refresh.
var input = readMarkdown(options)
while render(options, input: input) {
    options.companion = false // Never create duplicate splits on refresh.
    if let file = options.file, file != "-" { input = readMarkdown(options) }
}
