import Foundation
import AppKit

/// The geometry of the terminal pane the program is drawing into.
struct TermSize {
    var cols: Int
    var rows: Int
    var cellW: Int
    var cellH: Int

    var pixelW: Int { cols * cellW }
    var pixelH: Int { rows * cellH }
}

/// Colours reported by the terminal (OSC 10 / OSC 11).
struct TermColors {
    var foreground: NSColor
    var background: NSColor

    static let darkDefault = TermColors(
        foreground: NSColor(srgbRed: 0.87, green: 0.85, blue: 0.90, alpha: 1),
        background: NSColor(srgbRed: 0.07, green: 0.07, blue: 0.10, alpha: 1)
    )

    static let lightDefault = TermColors(
        foreground: NSColor(srgbRed: 0.12, green: 0.12, blue: 0.15, alpha: 1),
        background: NSColor(srgbRed: 0.99, green: 0.99, blue: 0.98, alpha: 1)
    )
}

enum Terminal {
    /// Open the output pane's tty, independently of piped stdin. On macOS,
    /// polling /dev/tty itself is unreliable; poll the concrete tty device.
    static func openTTY() -> Int32 {
        guard isatty(STDOUT_FILENO) == 1, let name = ttyname(STDOUT_FILENO) else { return -1 }
        return open(name, O_RDWR)
    }

    // MARK: - Size

    /// Ask Rex for the pane's exact size. The CLI reports the size the client
    /// last requested, which is the size images are actually drawn at.
    static func sizeFromRex() -> TermSize? {
        let env = ProcessInfo.processInfo.environment
        guard let session = env["REX_SESSION"], let block = env["REX_BLOCK"] else { return nil }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["rex", "block", "call", "-s", session, "-b", block, "size"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice

        do { try process.run() } catch { return nil }

        // A hung server must not hang the renderer.
        let deadline = Date().addingTimeInterval(4)
        while process.isRunning && Date() < deadline {
            usleep(5_000)
        }
        if process.isRunning {
            process.terminate()
            return nil
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        guard process.terminationStatus == 0,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let cols = obj["columns"] as? Int, cols > 0,
              let rows = obj["rows"] as? Int, rows > 0,
              let cw = obj["cell_width_px"] as? Int, cw > 0,
              let ch = obj["cell_height_px"] as? Int, ch > 0
        else { return nil }

        return TermSize(cols: cols, rows: rows, cellW: cw, cellH: ch)
    }

    /// The pty's own idea of its size, including pixel dimensions when the
    /// terminal fills them in.
    static func sizeFromIOCTL() -> TermSize? {
        var ws = winsize()
        guard ioctl(STDOUT_FILENO, TIOCGWINSZ, &ws) == 0 else { return nil }
        let cols = Int(ws.ws_col), rows = Int(ws.ws_row)
        guard cols > 0, rows > 0 else { return nil }
        let xp = Int(ws.ws_xpixel), yp = Int(ws.ws_ypixel)
        if xp > 0, yp > 0, xp % cols == 0, yp % rows == 0 {
            return TermSize(cols: cols, rows: rows, cellW: xp / cols, cellH: yp / rows)
        }
        return nil
    }

    /// Last resort: ask the terminal with CSI 16 t / 18 t.
    static func sizeFromCSI() -> TermSize? {
        guard isatty(STDOUT_FILENO) == 1 else { return nil }
        let tty = openTTY()
        guard tty >= 0 else { return nil }
        defer { close(tty) }
        var old = termios()
        guard tcgetattr(tty, &old) == 0 else { return nil }
        var raw = old
        cfmakeraw(&raw)
        raw.c_oflag |= tcflag_t(OPOST)
        tcsetattr(tty, TCSANOW, &raw)
        defer { tcsetattr(tty, TCSANOW, &old) }

        writeAll(STDOUT_FILENO, "\u{1b}[16t\u{1b}[18t")
        let reply = readReply(until: "t", timeout: 0.4, stopAfter: 2, fd: tty)

        let cell = firstMatch(in: reply, pattern: #"\x1b\[6;(\d+);(\d+)t"#)
        let chars = firstMatch(in: reply, pattern: #"\x1b\[8;(\d+);(\d+)t"#)
        guard let c = cell, let n = chars,
              let ch = Int(c.0), let cw = Int(c.1),
              let rows = Int(n.0), let cols = Int(n.1),
              ch > 4, cw > 2, rows > 0, cols > 0
        else { return nil }
        return TermSize(cols: cols, rows: rows, cellW: cw, cellH: ch)
    }

    static func detectSize() -> TermSize {
        if let s = sizeFromRex() { return s }
        if let s = sizeFromIOCTL() { return s }
        if let s = sizeFromCSI() { return s }
        return TermSize(cols: 80, rows: 24, cellW: 8, cellH: 16)
    }

    // MARK: - Colours and capabilities

    struct Probe {
        var colors: TermColors
        var kittyGraphics: Bool
    }

    static func probe(fallback: TermColors) -> Probe {
        var result = Probe(colors: fallback, kittyGraphics: false)
        guard isatty(STDOUT_FILENO) == 1 else { return result }
        let tty = openTTY()
        guard tty >= 0 else { return result }
        defer { close(tty) }

        var old = termios()
        guard tcgetattr(tty, &old) == 0 else { return result }
        var raw = old
        cfmakeraw(&raw)
        tcsetattr(tty, TCSANOW, &raw)
        defer { tcsetattr(tty, TCSADRAIN, &old) }

        writeAll(STDOUT_FILENO, "\u{1b}]10;?\u{1b}\\\u{1b}]11;?\u{1b}\\\u{1b}_Gi=1,a=q,t=d,f=24,s=1,v=1;AAAA\u{1b}\\")

        var reply = ""
        let deadline = Date().addingTimeInterval(0.6)
        while Date() < deadline {
            reply += readSome(timeout: 0.05, fd: tty)
            let hasColors = reply.contains("\u{1b}]10;") && reply.contains("\u{1b}]11;")
            let hasGraphics = reply.contains(";OK")
            if hasColors && hasGraphics { break }
        }

        if let fg = oscColor(in: reply, code: 10) { result.colors.foreground = fg }
        if let bg = oscColor(in: reply, code: 11) { result.colors.background = bg }
        result.kittyGraphics = reply.contains(";OK")
        return result
    }

    private static func oscColor(in reply: String, code: Int) -> NSColor? {
        // OSC 10 ; rgb:RRRR/GGGG/BBBB ST   or   OSC 10 ; #RRGGBB ST
        let pattern = "\u{1b}]\(code);([^\u{1b}\u{07}]+)"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: reply, range: NSRange(reply.startIndex..., in: reply)),
              let range = Range(match.range(at: 1), in: reply)
        else { return nil }
        return parseColor(String(reply[range]))
    }

    private static func parseColor(_ value: String) -> NSColor? {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("rgb:") {
            let parts = text.dropFirst(4).split(separator: "/")
            guard parts.count == 3 else { return nil }
            func component(_ s: Substring) -> CGFloat? {
                guard let v = UInt32(s, radix: 16) else { return nil }
                let maxV = CGFloat((1 << (4 * s.count)) - 1)
                return CGFloat(v) / maxV
            }
            guard let r = component(parts[0]), let g = component(parts[1]), let b = component(parts[2]) else { return nil }
            return NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
        }
        if text.hasPrefix("#") {
            let hex = String(text.dropFirst())
            guard hex.count == 6 || hex.count == 3, let v = UInt32(hex, radix: 16) else { return nil }
            if hex.count == 6 {
                return NSColor(srgbRed: CGFloat((v >> 16) & 0xff) / 255,
                               green: CGFloat((v >> 8) & 0xff) / 255,
                               blue: CGFloat(v & 0xff) / 255, alpha: 1)
            }
            let r = CGFloat((v >> 8) & 0xf) / 15, g = CGFloat((v >> 4) & 0xf) / 15, b = CGFloat(v & 0xf) / 15
            return NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
        }
        return nil
    }

    // MARK: - Kitty graphics

    /// Draw a PNG at the cursor, sized to `cols` x `rows` cells, then advance
    /// the cursor below it so the next page stacks directly underneath.
    static func emitKittyImage(_ png: Data, cols: Int, rows: Int, imageID: UInt32) {
        let base64 = png.base64EncodedString()
        var out = Data()
        var index = base64.startIndex
        var first = true

        while index < base64.endIndex {
            let end = base64.index(index, offsetBy: 4096, limitedBy: base64.endIndex) ?? base64.endIndex
            let chunk = base64[index..<end]
            let more = end < base64.endIndex ? 1 : 0

            if first {
                out.append(contentsOf: "\u{1b}_Ga=T,f=100,q=2,C=1,i=\(imageID),c=\(cols),r=\(rows),m=\(more);".utf8)
                first = false
            } else {
                out.append(contentsOf: "\u{1b}_Gm=\(more);".utf8)
            }
            out.append(contentsOf: chunk.utf8)
            out.append(contentsOf: "\u{1b}\\".utf8)
            index = end
        }

        // C=1 leaves the cursor at the image's top-left, so walk down past it.
        out.append(contentsOf: String(repeating: "\r\n", count: rows).utf8)
        writeAll(STDOUT_FILENO, out)
    }

    // MARK: - Program status (OSC 7501)

    static func setProgramStatus(_ state: String, message: String? = nil) {
        guard ProcessInfo.processInfo.environment["REX_SESSION"] != nil else { return }
        var payload = "state=\(state):app=rexmd"
        if let message {
            payload += ":msg=" + Data(message.utf8).base64EncodedString()
        }
        writeAll(STDOUT_FILENO, "\u{1b}]7501;\(payload)\u{1b}\\")
    }

    // MARK: - Low level

    private static func writeAll(_ fd: Int32, _ string: String) {
        writeAll(fd, Data(string.utf8))
    }

    private static func writeAll(_ fd: Int32, _ data: Data) {
        data.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let n = write(fd, buffer.baseAddress!.advanced(by: offset), buffer.count - offset)
                if n <= 0 { break }
                offset += n
            }
        }
    }

    private static func readSome(timeout: TimeInterval, fd: Int32) -> String {
        var fds = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        let ready = poll(&fds, 1, Int32(timeout * 1000))
        guard ready > 0, (fds.revents & Int16(POLLIN)) != 0 else { return "" }
        var buffer = [UInt8](repeating: 0, count: 1024)
        let n = read(fd, &buffer, buffer.count)
        guard n > 0 else { return "" }
        return String(decoding: buffer[0..<n], as: UTF8.self)
    }

    /// Read whatever the terminal sends back, stopping after `stopAfter`
    /// occurrences of `marker` or when the timeout expires.
    private static func readReply(until marker: String, timeout: TimeInterval, stopAfter: Int, fd: Int32) -> String {
        var data = Data()
        let deadline = Date().addingTimeInterval(timeout)
        let markerBytes = Array(marker.utf8)
        var found = 0

        while Date() < deadline {
            var fds = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&fds, 1, 20)
            guard ready > 0, (fds.revents & Int16(POLLIN)) != 0 else { continue }

            var buffer = [UInt8](repeating: 0, count: 1024)
            let n = read(fd, &buffer, buffer.count)
            if n <= 0 { break }
            data.append(contentsOf: buffer[0..<n])

            let bytes = Array(data)
            found = 0
            if !markerBytes.isEmpty, bytes.count >= markerBytes.count {
                var i = 0
                while i <= bytes.count - markerBytes.count {
                    if Array(bytes[i..<(i + markerBytes.count)]) == markerBytes {
                        found += 1
                        i += markerBytes.count
                    } else {
                        i += 1
                    }
                }
            }
            if found >= stopAfter { break }
        }
        return String(decoding: data, as: UTF8.self)
    }

    private static func firstMatch(in text: String, pattern: String) -> (String, String)? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges >= 3,
              let a = Range(match.range(at: 1), in: text),
              let b = Range(match.range(at: 2), in: text)
        else { return nil }
        return (String(text[a]), String(text[b]))
    }
}
