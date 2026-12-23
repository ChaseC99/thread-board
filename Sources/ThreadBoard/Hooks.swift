import Foundation

enum Hooks {
    static let path = home.appendingPathComponent(".codex/hooks.json")
    static let command =
        "'" + home.appendingPathComponent("Applications/Agent Desk.app/Contents/MacOS/Observe").path + "'"
    static let names = ["UserPromptSubmit", "PermissionRequest", "PreModelRequest", "Stop", "Interrupt"]
    static func definition() throws -> Data {
        let rows = Dictionary(
            uniqueKeysWithValues: names.map {
                ($0, [["hooks": [["type": "command", "command": command, "timeout": 2] as Dict]]])
            })
        return try JSONSerialization.data(
            withJSONObject: ["hooks": rows], options: [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes])
    }
    static var installed: Bool {
        guard let current = try? Data(contentsOf: path), let expected = try? definition() else { return false }
        return current == expected
    }
    static func setup() throws {
        try definition().write(to: path, options: .withoutOverwriting)
    }
}
