import Foundation

enum Companion {
    static func open(text: String) {
        let env = ProcessInfo.processInfo.environment
        guard let session = env["REX_SESSION"], let block = env["REX_BLOCK"] else {
            log("--companion must run inside a Rex pane")
            exit(1)
        }
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("rexmd-text-\(UUID().uuidString).txt")
        do {
            try text.write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        } catch {
            log("cannot save companion text: \(error.localizedDescription)")
            exit(1)
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        // Arguments never become shell source. The companion removes only its snapshot.
        process.arguments = ["rex", "run", "-s", session, "-b", block,
                             "--split=right", "--focus=false", "--label", "rexmd text",
                             "--shell=none", "--", "/bin/sh", "-c",
                             "trap 'rm -f -- \"$1\"' EXIT; /usr/bin/less -- \"$1\"",
                             "rexmd-text", file.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
            if process.terminationStatus == 0 { return }
        } catch {
            log("cannot start Rex companion: \(error.localizedDescription)")
        }
        try? FileManager.default.removeItem(at: file)
        log("Rex could not create the companion pane")
        exit(1)
    }
}
