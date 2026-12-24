import Foundation

// Claude Desktop caches regular chats in Chromium's IndexedDB. Only a human
// message's created_at is a send. Fetch, open and conversation times all
// change independently of sends.
struct ClaudeMessages {
    private var cached = [UUID: (sequence: UInt64, sent: Double)]()

    mutating func read(in directory: URL, includeTables: Bool) -> [String: Double] {
        let records = ClaudeStorage.read(in: directory, includeTables: includeTables) { key in
            // Single-byte database/store/index IDs followed by a UTF-16BE UUID key.
            guard key.count == 78, key.first == 0, key.dropFirst(4).starts(with: [1, 36]) else { return false }
            let index = key[key.startIndex + 3]
            return index == 1 || index == 3 // Object data or its external value descriptor.
        }
        var prompts = [String: Double]()
        var next = [UUID: (sequence: UInt64, sent: Double)]()
        for (key, record) in records where key[key.startIndex + 3] == 1 {
            guard let name = String(data: key.dropFirst(6), encoding: .utf16BigEndian),
                  let uuid = UUID(uuidString: name) else { continue }
            let sent: Double
            if let old = cached[uuid], old.sequence == record.sequence {
                sent = old.sent
            } else {
                var value = record.value
                guard value.readVarint() != nil else { continue } // IndexedDB record version
                if value.starts(with: [0xff, 0x11, 1]) {
                    var blobKey = Data(key)
                    blobKey[3] = 3
                    guard let descriptor = records[blobKey]?.value,
                          let blob = Self.readBlob(in: directory, database: key[key.startIndex + 1],
                                                   reference: value.dropFirst(3), descriptor: descriptor) else { continue }
                    value = blob
                }
                if value.starts(with: [0xff, 0x11, 2]) {
                    guard let raw = ClaudeTable.unpackSnappy(value.dropFirst(3), limit: 8 * 1024 * 1024) else { continue }
                    value = raw
                }
                var transcript = ClaudeTranscript(input: value)
                guard let time = transcript.lastPrompt(for: name) else { continue }
                sent = time
            }
            next[uuid] = (record.sequence, sent)
            let id = Entry.chatPrefix + uuid.uuidString.lowercased()
            prompts[id] = max(prompts[id] ?? 0, sent)
        }
        cached = next
        return prompts
    }

    // Long conversations use an external Blink value. Only follow a matching
    // value wrapper, never an attachment or a path supplied by the chat.
    private static func readBlob(in directory: URL, database: UInt8, reference: Data, descriptor: Data) -> Data? {
        var ref = reference, info = descriptor
        guard let size = ref.readVarint(), size <= 4 * 1024 * 1024, ref.readVarint() == 0,
              info.popFirst() == 0, let number = info.readVarint(), let length = info.readVarint(),
              String(data: info.prefix(length * 2), encoding: .utf16BigEndian) == "application/vnd.blink-idb-value-wrapper"
        else { return nil }
        info = info.dropFirst(length * 2)
        guard info.readVarint() == size else { return nil }
        let root = directory.deletingPathExtension().appendingPathExtension("blob")
        let folder = String(format: "%02x", (number >> 8) & 255)
        let url = root.appending(path: String(database, radix: 16)).appending(path: folder)
            .appending(path: String(number, radix: 16))
        guard url.resolvingSymlinksInPath().path.hasPrefix(root.resolvingSymlinksInPath().path + "/"),
              let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              info.isRegularFile == true, info.isSymbolicLink != true,
              let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        guard let data = try? file.read(upToCount: size), data.count == size else { return nil }
        return data
    }
}

// Walk the JSON-like subset of V8's serialized values used by hub_transcript.
// Skip strings by length so text, attachments and nested tool data cannot
// masquerade as message metadata. Reject unknown or incomplete structures.
private struct ClaudeTranscript {
    var input: Data
    private enum Scope { case root, tree, messages, message, other }
    private enum Invalid: Error { case format }
    private var newest: Double?
    private var conversation: Data?
    private var isTranscript = false

    init(input: Data) { self.input = input }

    mutating func lastPrompt(for id: String) -> Double? {
        // Blink version 21, 12 bytes of trailer metadata, then V8 version 16.
        guard input.starts(with: [0xff, 0x15, 0xfe]), input.dropFirst(15).starts(with: [0xff, 0x10]) else { return nil }
        input = input.dropFirst(17)
        do { _ = try value(.root) } catch { return nil }
        guard input.isEmpty, isTranscript, conversation?.elementsEqual(id.utf8) == true else { return nil }
        return newest
    }

    private mutating func number() throws -> Int {
        guard let n = input.readVarint() else { throw Invalid.format }
        return n
    }

    private mutating func value(_ scope: Scope, depth: Int = 0) throws -> Data? {
        while input.first == 0 { input = input.dropFirst() } // Alignment padding
        guard depth < 64, let tag = input.popFirst() else { throw Invalid.format }
        switch Unicode.Scalar(tag) {
        case "\"", "S", "c": // One-byte, UTF-8 or UTF-16 string
            let length = try number()
            guard length <= input.count else { throw Invalid.format }
            defer { input = input.dropFirst(length) }
            return tag == UInt8(ascii: "c") ? nil : input.prefix(length)
        case "I", "U", "^": _ = try number() // Integer or object reference
        case "N", "D": // Double or Date
            guard input.count >= 8 else { throw Invalid.format }
            input = input.dropFirst(8)
        case "0", "T", "F", "_", "-": break // null, true, false, undefined, hole
        case "o", "A", "a": try container(Unicode.Scalar(tag), scope: scope, depth: depth)
        default: throw Invalid.format
        }
        return nil
    }

    private mutating func container(_ tag: Unicode.Scalar, scope: Scope, depth: Int) throws {
        // Dense arrays encode elements first. Sparse arrays encode them as
        // indexed properties. Objects only have properties.
        let length = tag == "o" ? 0 : try number()
        let end = UInt8(ascii: tag == "o" ? "{" : (tag == "A" ? "$" : "@"))
        let element: Scope = scope == .messages ? .message : .other
        if tag == "A" {
            for _ in 0..<length { _ = try value(element, depth: depth + 1) }
        }
        var human = false
        var created: Data?
        var count = 0
        while input.first != end {
            let key = try value(.other, depth: depth + 1)
            var child: Scope = tag == "a" ? element : .other
            if scope == .root, key?.elementsEqual("tree".utf8) == true { child = .tree }
            if scope == .tree, key?.elementsEqual("messages".utf8) == true { child = .messages }
            let field = try value(child, depth: depth + 1)
            count += 1
            guard let key else { continue }
            if scope == .tree {
                if key.elementsEqual("kind".utf8) { isTranscript = field?.elementsEqual("hub_transcript".utf8) == true }
                if key.elementsEqual("conversationUuid".utf8) { conversation = field }
            } else if scope == .message {
                if key.elementsEqual("sender".utf8) { human = field?.elementsEqual("human".utf8) == true }
                if key.elementsEqual("created_at".utf8) { created = field }
            }
        }
        input = input.dropFirst()
        guard try number() == count else { throw Invalid.format }
        if tag != "o", try number() != length { throw Invalid.format }
        if human, let created, created.count <= 40, let stamp = String(data: created, encoding: .utf8) {
            let iso = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
            if let date = (try? iso.parse(stamp)) ?? (try? Date.ISO8601FormatStyle().parse(stamp)) {
                newest = max(newest ?? 0, date.timeIntervalSince1970)
            }
        }
    }
}
