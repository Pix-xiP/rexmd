import Foundation

/// An opt-in pager. Ordinary rexmd output still goes into normal scrollback.
enum Viewer {
    static func run(directory: URL, text: String, cols: Int, rows: Int) {
        let tty = open("/dev/tty", O_RDWR)
        guard tty >= 0 else { log("viewer needs a controlling terminal"); exit(1) }
        defer { close(tty) }
        var original = termios()
        guard tcgetattr(tty, &original) == 0 else { log("cannot read terminal settings"); exit(1) }
        var raw = original
        cfmakeraw(&raw)
        raw.c_oflag |= tcflag_t(OPOST)
        tcsetattr(tty, TCSANOW, &raw)
        func output(_ value: String) { FileHandle.standardOutput.write(Data(value.utf8)) }
        output("\u{1b}[?1049h\u{1b}[?25l")
        defer {
            output("\u{1b}_Ga=d,d=I,i=424242,q=2\u{1b}\\\u{1b}[?25h\u{1b}[?1049l")
            tcsetattr(tty, TCSANOW, &original)
        }
        let files = ((try? FileManager.default.contentsOfDirectory(at: directory,
                     includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "png" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        let lines = text.components(separatedBy: "\n").flatMap { line -> [String] in
            // Wrap for the text pager without changing the clipboard text.
            if line.isEmpty { return [""] }
            var rest = line[...]
            var result: [String] = []
            while !rest.isEmpty {
                let end = rest.index(rest.startIndex, offsetBy: max(1, cols - 1), limitedBy: rest.endIndex) ?? rest.endIndex
                result.append(String(rest[..<end]))
                rest = rest[end...]
            }
            return result
        }
        let height = max(1, rows - 2)
        var textMode = false
        var imagePage = 0
        var textPage = 0
        while true {
            output("\u{1b}_Ga=d,d=I,i=424242,q=2\u{1b}\\\u{1b}[2J\u{1b}[H")
            let count = textMode ? max(1, (lines.count + height - 1) / height) : max(1, files.count)
            let page = textMode ? textPage : imagePage
            if textMode {
                output(lines.dropFirst(page * height).prefix(height).joined(separator: "\r\n"))
            } else if page < files.count, let data = try? Data(contentsOf: files[page]) {
                Terminal.emitKittyImage(data, cols: cols, rows: height, imageID: 424242)
            }
            output("\u{1b}[\(rows);1H\u{1b}[2K\(textMode ? "Text" : "Rendered") \(page + 1)/\(count) · t toggle · n/p page · q quit")
            var key: UInt8 = 0
            guard read(tty, &key, 1) == 1 else { break }
            switch key {
            case 113, 3, 4: return
            case 116: textMode.toggle()
            case 110, 32, 106:
                if textMode { textPage = min(count - 1, textPage + 1) }
                else { imagePage = min(count - 1, imagePage + 1) }
            case 112, 107:
                if textMode { textPage = max(0, textPage - 1) }
                else { imagePage = max(0, imagePage - 1) }
            default: break
            }
        }
    }
}
