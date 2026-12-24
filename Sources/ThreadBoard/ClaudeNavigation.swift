import Foundation

// Session Storage supplies display names only. A visit is never a prompt.
enum ClaudeNavigation {
    private struct Visit: Decodable {
        let kind, href, title: String?
    }

    private static let marker = Data("-cmdk-navigation-history:".utf8)

    private static func isHistory(_ key: Data) -> Bool {
        key.range(of: marker) != nil && String(decoding: key, as: UTF8.self).wholeMatch(
            of: #/map-[0-9]+-cmdk-navigation-history:[a-fA-F0-9-]+(?::[a-fA-F0-9-]+)*/#) != nil
    }

    static func read(in directory: URL) -> [String: String] {
        let records = ClaudeStorage.read(in: directory, matching: isHistory)
        // Chromium stores sessionStorage strings in UTF-16LE.
        guard let newest = records.values.max(by: { $0.sequence < $1.sequence }),
              let visits = try? JSONDecoder().decode([Visit].self, from: newest.value) else { return [:] }
        var titles = [String: String]()
        for visit in visits where visit.kind == "chat" {
            guard let href = visit.href, href.hasPrefix("/chat/"),
                  let uuid = UUID(uuidString: String(href.dropFirst(6))), let title = visit.title else { continue }
            let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
            let id = Entry.chatPrefix + uuid.uuidString.lowercased()
            if !name.isEmpty, titles[id] == nil {
                titles[id] = String(name.prefix(100).prefix { !$0.isNewline })
            }
        }
        return titles
    }
}
