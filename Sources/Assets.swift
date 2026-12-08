import Foundation

enum Assets {
    static let markedJS = load("marked.min")
    static let highlightJS = load("highlight")

    private static func load(_ name: String) -> String {
        guard let url = Bundle.module.url(forResource: name, withExtension: "js"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            FileHandle.standardError.write(Data(
                "rexmd: cannot load \(name).js; keep the SwiftPM resource bundle beside the executable\n".utf8
            ))
            exit(1)
        }
        return text
    }
}
