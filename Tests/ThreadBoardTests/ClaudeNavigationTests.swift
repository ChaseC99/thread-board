import Foundation
import Testing

@testable import ThreadBoard

final class ClaudeNavigationTests {
    private let temp = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).resolvingSymlinksInPath()
    private var id: String { Entry.chatPrefix + uuid }

    init() throws { try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: temp) }

    private let uuid = UUID().uuidString.lowercased()
    private let key = "map-12-cmdk-navigation-history:\(UUID().uuidString):\(UUID().uuidString)"

    private func visit(_ time: Int64, title: String = "Ideas 🗺️") -> Dict {
        ["kind": "chat", "href": "/chat/" + uuid, "title": title, "at": time]
    }

    private func varint(_ size: Int) -> Data {
        var n = size
        var result = Data()
        while n >= 128 {
            result.append(UInt8(n & 127) | 128)
            n >>= 7
        }
        result.append(UInt8(n))
        return result
    }

    private func field(_ data: Data) -> Data { varint(data.count) + data }

    private func batch(_ visits: [Dict], storageKey: String? = nil) throws -> Data {
        let json = try JSONSerialization.data(withJSONObject: visits)
        let value = try #require(String(decoding: json, as: UTF8.self).data(using: .utf16LittleEndian))
        var bytes = Data(repeating: 0, count: 12)
        bytes[8] = 2
        bytes += Data([1]) + field(Data("other".utf8)) + field(Data("ignored".utf8))
        bytes += Data([1]) + field(Data((storageKey ?? key).utf8)) + field(value)
        return bytes
    }

    private func record(_ bytes: Data, type: UInt8 = 1) -> Data {
        Data([0, 0, 0, 0, UInt8(bytes.count & 255), UInt8(bytes.count >> 8), type]) + bytes
    }

    private func titles(_ bytes: Data) throws -> [String: String] {
        try bytes.write(to: temp.appending(path: "000001.log"))
        return ClaudeNavigation.read(in: temp)
    }

    @Test func onlyNavigationMetadata() throws {
        let data = try batch([
            visit(50000),
            ["kind": "project", "href": "/chat/" + uuid, "at": 55000],
            ["kind": "chat", "href": "/chat/invalid", "at": 56000],
            ["kind": "chat", "href": "/chat/" + uuid + "?x=1", "at": 57000],
            ["kind": "chat", "href": "/epitaxy/local_" + uuid, "at": 58000],
        ])
        #expect(try titles(record(data)) == [id: "Ideas 🗺️"])
        let unrelated = try batch([visit(51000)], storageKey: "other-" + key)
        #expect(try titles(record(unrelated)).isEmpty)
    }

    @Test func fragmentedWriteAndIncompleteTail() throws {
        let old = record(try batch([visit(50000)]))
        let next = try batch([visit(60000, title: "Changed")])
        let split = next.count - 13
        let pad = record(Data(repeating: 0, count: 32768 - old.count - split - 14))
        let first = old + pad + record(next.prefix(split), type: 2)
        let complete = first + record(next.suffix(13), type: 4)
        #expect(first.count == 32768)
        #expect(try titles(complete.dropLast())[id] == "Ideas 🗺️")
        #expect(try titles(complete)[id] == "Changed")
        #expect(try titles(record(next, type: 4)).isEmpty)
    }

    @Test func compactedTableUsesNewestSequence() throws {
        // One compressed data block with two versions of the same key and
        // an uncompressed index. A table stores newer revisions first.
        let restarts = Data([0, 0, 0, 0, 1, 0, 0, 0])
        let newer = Data([0, 9, 1, 65, 1, 7, 0, 0, 0, 0, 0, 0, 50])
        let older = Data([1, 8, 1, 1, 6, 0, 0, 0, 0, 0, 0, 49])
        let raw = newer + older + restarts
        let packed = Data([UInt8(raw.count), UInt8((raw.count - 1) << 2)]) + raw
        var table = packed + Data([1, 0, 0, 0, 0])
        let index = Data([0, 1, 2, 65, 0, UInt8(packed.count)]) + restarts
        let footer = Data([0, 0, UInt8(table.count), UInt8(index.count)]) + Data(repeating: 0, count: 36)
        table += index + Data(repeating: 0, count: 5)
        table += footer + Data([0x57, 0xfb, 0x80, 0x8b, 0x24, 0x75, 0x47, 0xdb])
        let file = temp.appending(path: "000001.ldb")
        try table.write(to: file)
        let values = ClaudeStorage.read(in: temp) { $0 == Data([65]) }
        #expect(values[Data([65])]?.value == Data([50]))
        try table.dropLast().write(to: file)
        #expect(ClaudeStorage.read(in: temp, matching: { _ in true }).isEmpty)
        #expect(ClaudeTable.unpackSnappy(Data([6, 4, 65, 66, 1, 2])) == Data("ABABAB".utf8))
        #expect(ClaudeTable.unpackSnappy(Data([6, 4, 65, 66, 1, 0])) == nil, "Invalid copy offset")
    }

    // A minimal serialized IndexedDB conversation, including misleading
    // metadata inside message content. Both array encodings occur in Desktop.
    private func transcript(_ messages: [(String, Double)], sparse: Bool = false) -> Data {
        func string(_ value: String) -> Data { Data([34]) + field(Data(value.utf8)) }
        func object(_ fields: [(String, Data)]) -> Data {
            var result = Data([111])
            for (key, value) in fields { result += string(key) + value }
            return result + Data([123, UInt8(fields.count)])
        }
        func timestamp(_ time: Double) -> Data {
            string(Date(timeIntervalSince1970: time).ISO8601Format(.init(includingFractionalSeconds: true)))
        }
        let nested = object([("sender", string("human")), ("created_at", timestamp(5999)),
                             ("text", string("private body"))])
        let count = UInt8(messages.count)
        var array = Data([sparse ? 97 : 65, count])
        for (index, message) in messages.enumerated() {
            if sparse { array += Data([73, UInt8(index * 2)]) }
            array += object([("sender", string(message.0)), ("content", nested), ("created_at", timestamp(message.1))])
        }
        array += Data([sparse ? 64 : 36, sparse ? count : 0, count])
        let tree = object([("kind", string("hub_transcript")), ("conversationUuid", string(uuid)), ("messages", array)])
        var header = Data([0xff, 0x15, 0xfe]) + Data(repeating: 0, count: 12) + Data([0xff, 0x10])
        header += object([("conversationUpdatedAt", timestamp(5900)), ("tree", tree)])
        return header
    }

    private func journal(_ raw: Data, sequence: UInt8 = 1, blob: Bool = false) throws -> Data {
        let suffix = try #require(uuid.data(using: .utf16BigEndian))
        func write(_ index: UInt8, _ value: Data) -> Data {
            let key = Data([0, 4, 1, index, 1, 36]) + suffix
            return Data([1]) + field(key) + field(value)
        }
        var bytes = Data(repeating: 0, count: 12)
        bytes[0] = sequence
        bytes[8] = blob ? 2 : 1
        if blob {
            // Snappy literal in an external Blink wrapper.
            let size = raw.count - 1
            var packed = Data([0xff, 0x11, 2]) + varint(raw.count)
            packed += Data([244, UInt8(size & 255), UInt8(size >> 8)]) + raw
            let dir = temp.appending(path: "test.blob/4/00")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try packed.write(to: dir.appending(path: "1c"))
            bytes += write(1, Data([1, 0xff, 0x11, 1]) + varint(packed.count) + Data([0]))
            let type = try #require("application/vnd.blink-idb-value-wrapper".data(using: .utf16BigEndian))
            bytes += write(3, Data([0, 28, 39]) + type + varint(packed.count))
        } else {
            bytes += write(1, Data([1]) + raw)
        }
        return record(bytes)
    }

    @Test func onlyHumanMessageCreationTimes() throws {
        let dir = temp.appending(path: "test.leveldb")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appending(path: "000001.log")
        var messages = ClaudeMessages()
        try journal(transcript([("assistant", 5500)])).write(to: file)
        #expect(messages.read(in: dir, includeTables: true).isEmpty)
        let raw = transcript([("human", 5100), ("assistant", 5200), ("human", 5300.25), ("assistant", 5400)], sparse: true)
        try journal(raw, sequence: 2).write(to: file)
        #expect(messages.read(in: dir, includeTables: true) == [id: 5300.25])
        try journal(raw.dropLast(), sequence: 3).write(to: file)
        #expect(messages.read(in: dir, includeTables: true).isEmpty)
        try journal(raw, sequence: 4, blob: true).write(to: file)
        #expect(messages.read(in: dir, includeTables: true) == [id: 5300.25])
    }

    @MainActor
    @Test func onlyRecentSendsCanAddReorderOrUnarchiveChats() throws {
        let desk = Desk(support: temp)
        let codex = Entry(id: uuid, title: "Code", path: "/repo", updated: 6000, lastPromptAt: 5100)
        desk.ingest([codex])
        desk.open(codex, at: 5200) { _ in true }
        var snapshot = ClaudeSnapshot(chats: [], processes: [:], titles: [id: "Visited"])
        desk.ingestClaude(snapshot, at: 6000)
        for invalid in [2400.0, 6001] {
            snapshot.promptTimes = [id: invalid]
            desk.ingestClaude(snapshot, at: 6000)
        }
        #expect(desk.data.tasks[id] == nil)
        #expect(desk.isCurrent(codex))
        snapshot.promptTimes = [id: 5000]
        desk.ingestClaude(snapshot, at: 6000)
        desk.now = 6000
        let chat = try #require(desk.data.tasks[id])
        #expect(chat.url.absoluteString == "claude://claude.ai/chat/" + uuid)
        #expect(chat.project == nil && chat.activity == nil)
        #expect(desk.phase(chat) == .untracked && desk.checkmark(chat) == .hidden)
        #expect(desk.blocks().map(\.id) == [codex.id, id])
        snapshot.titles[id] = "Revisited"
        snapshot.promptTimes = [:]
        desk.ingestClaude(snapshot, at: 6000)
        desk.now = 6000
        #expect(desk.blocks(menu: true).map(\.id) == [codex.id, id])
        #expect(desk.data.tasks[id]?.lastPromptAt == 5000 && desk.isCurrent(codex))
        desk.archive([id])
        snapshot.promptTimes = [id: 5000]
        desk.ingestClaude(snapshot, at: 6000)
        #expect(desk.data.done[id] != nil)
        snapshot.titles = [:]
        snapshot.promptTimes = [id: 6100]
        desk.ingestClaude(snapshot, at: 6200)
        desk.now = 6200
        #expect(desk.data.done[id] == nil && !desk.isCurrent(codex))
        #expect(desk.data.tasks[id]?.title == "Revisited")
        #expect(desk.blocks().map(\.id) == [id, codex.id])
        #expect(desk.blocks(menu: true).map(\.id) == [id, codex.id])
        desk.now = 9700
        #expect(desk.blocks().allSatisfy { $0.archived })
    }

    @MainActor
    @Test func priorVisitTimesAreIgnoredOnRelaunch() throws {
        let old = Desk(support: temp)
        old.ingest([Entry(id: id, title: "Visited", path: "", updated: 5999)])
        old.data.aliases[id] = "Saved name"
        let group = Folder(name: "Saved group")
        old.data.groups = [group]
        old.data.move([id], to: group.id)
        let desk = Desk(support: temp)
        desk.now = 6000
        #expect(desk.blocks().first?.archived == true)
        #expect(desk.blocks(menu: true).first?.archived == true)
        desk.ingest([Entry(id: uuid, title: "Code", path: "/repo", updated: 5000, lastPromptAt: 5000)])
        desk.data.move([uuid], to: group.id)
        #expect(desk.blocks().first?.items.map(\.id) == [uuid])
        desk.ingestClaude(ClaudeSnapshot(chats: [], processes: [:], promptTimes: [id: 5000]), at: 6000)
        desk.now = 6000
        #expect(desk.blocks().first?.items.count == 2)
        desk.now = 8600
        let chat = try #require(desk.data.tasks[id])
        #expect(desk.title(chat) == "Saved name" && desk.ageStamp(chat) == 5000)
        #expect(desk.blocks().first?.archived == true)
    }

    @MainActor
    @Test func respondsToSendsWithoutNavigationAndIgnoresReopens() async throws {
        let feed = ClaudeFeed(root: temp)
        try FileManager.default.createDirectory(at: feed.navigation, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: feed.messages, withIntermediateDirectories: true)
        let desk = Desk(support: temp.appending(path: "board"))
        var started = false
        var title: String?
        let monitor = ClaudeMonitor(feed: feed) {
            desk.ingestClaude($0)
            title = $0.titles[self.id]
            started = true
        }
        monitor.start()
        defer { withExtendedLifetime(monitor) {} }
        func waitFor(_ stage: String, _ condition: () -> Bool) async throws {
            for _ in 0..<100 {
                if condition() { return }
                try await Task.sleep(for: .milliseconds(40))
            }
            try #require(condition(), "Timed out waiting for \(stage)")
        }
        try await waitFor("initial snapshot") { started }
        let now = Date.now.timeIntervalSince1970.rounded(.down)
        try record(batch([visit(Int64(now * 1000))])).write(to: feed.navigation.appending(path: "000009.log"))
        try await waitFor("visit") { title == "Ideas 🗺️" }
        #expect(desk.data.tasks[id] == nil)
        let file = feed.messages.appending(path: "000010.log")
        try journal(transcript([("human", now - 50)])).write(to: file)
        try await waitFor("send") { desk.data.tasks[id]?.lastPromptAt == now - 50 }
        desk.archive([id])
        try record(batch([visit(Int64(now * 1000), title: "Revisited")])).write(to: feed.navigation.appending(path: "000010.log"))
        try await waitFor("rotated navigation log") { title == "Revisited" }
        #expect(desk.data.done[id] != nil)
        try journal(transcript([("human", now - 10)]), sequence: 2).write(to: file)
        try await waitFor("follow-up") { desk.data.tasks[id]?.lastPromptAt == now - 10 }
        #expect(desk.data.done[id] == nil && desk.data.tasks.count == 1)
        let saved = try String(contentsOf: desk.file, encoding: .utf8)
        #expect(!saved.contains("private body"))
    }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["THREAD_BOARD_CHAT_LIVE_TESTS"] == "1"))
func claudeChatPrompts() async throws {
    let snapshot = await ClaudeFeed().read()
    try #require(!snapshot.promptTimes.isEmpty, "Expected a locally cached Claude chat with a human message")
    #expect(snapshot.promptTimes.allSatisfy { $0.key.hasPrefix(Entry.chatPrefix) && $0.value > 0 })
}
