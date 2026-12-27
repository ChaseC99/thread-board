import Foundation
import Testing

@testable import ThreadBoard

extension ClaudeMonitor {
    func waitFor(_ stage: String, _ condition: () -> Bool) async throws {
        // The FSEvents callback holds an unretained reference to the monitor.
        defer { withExtendedLifetime(self) {} }
        let deadline = ContinuousClock.now + .seconds(4)
        while ContinuousClock.now < deadline {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(condition(), "Timed out waiting for \(stage)")
    }
}

@MainActor
final class ClaudeTests {
    private let root: URL
    private let desk: Desk
    private let feed: ClaudeFeed
    private let chatFile: URL
    private let processFile: URL
    private let id = "local_" + UUID().uuidString.lowercased()
    private let cli = UUID().uuidString.lowercased()

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).resolvingSymlinksInPath()
        desk = Desk(support: root.appending(path: "board"))
        feed = ClaudeFeed(root: root)
        let account = feed.history.appending(path: "org/user")
        try FileManager.default.createDirectory(at: account, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: feed.sessions, withIntermediateDirectories: true)
        chatFile = account.appending(path: id + ".json")
        processFile = feed.sessions.appending(path: "\(getpid()).json")
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    private func save(_ fields: Dict, to url: URL, atomic: Bool = true) throws {
        try JSONSerialization.data(withJSONObject: fields).write(to: url, options: atomic ? .atomic : [])
    }

    private var chat: Dict {
        ["sessionId": id, "cliSessionId": cli, "title": "Build docs\nSecond line",
         "createdAt": 10000, "lastActivityAt": 80000, "lastFocusedAt": 90000,
         "latestUserFrameAt": 20000, "lastTurnEdgeAt": 25000, "completedTurns": 1,
         "originCwd": "/code/Shared", "cwd": "/code/worktree", "isArchived": false,
         "promptAppendSnapshot": "never persist this"]
    }

    private func process(_ status: String, waiting: String? = nil) -> Dict {
        var fields: Dict = [
            "entrypoint": "claude-desktop", "sessionId": cli, "hostSessionId": id, "pid": getpid(),
            "status": status, "promptedAt": 40000, "statusUpdatedAt": 41000,
        ]
        fields["waitingFor"] = waiting
        return fields
    }

    private func update() async throws -> Entry {
        desk.ingestClaude(await feed.read())
        desk.now = 60
        return try #require(desk.data.tasks[id])
    }

    @Test func mixedListAndLinks() async throws {
        let codex = Entry(id: String(id.dropFirst(6)), title: "One", path: "/other", updated: 26, lastPromptAt: 21)
        desk.ingest([codex])
        try save(chat, to: chatFile)
        let row = try await update()
        #expect(row.title == "Build docs" && row.project == "Shared")
        #expect(row.lastPromptAt == 20 && row.updated == 25)
        #expect(desk.blocks().map(\.id) == [codex.id, id])
        #expect(desk.blocks(newestLast: true).map(\.id) == [id, codex.id])
        #expect(desk.data.recentProjects.map(\.path) == ["/other"])
        #expect(desk.phase(row) == .finished && desk.checkmark(row) == .unopened)
        desk.open(row, at: 60) { $0.absoluteString == "claude://claude.ai/epitaxy/" + self.id }
        #expect(desk.isCurrent(row) && desk.checkmark(row) == .opened)
        #expect(codex.url.absoluteString == "codex://threads/" + codex.id)
        let group = Folder(name: "Release")
        desk.data.groups = [group]
        desk.data.move([id, codex.id], to: group.id)
        #expect(desk.blocks(menu: true).first?.items.count == 2)
        desk.search.text = "claude"
        #expect(desk.blocks().first?.items == [row])
        desk.search.text = "sha"
        #expect(desk.projectSuggestions(in: desk.blocks()).map(\.key) == ["Shared"])
        desk.search = BoardSearch(project: "Shared")
        #expect(desk.blocks().first?.items == [row])
        let saved = try String(contentsOf: desk.file, encoding: .utf8)
        #expect(!saved.contains("never persist this"))
        let restored = Desk(support: desk.file.deletingLastPathComponent())
        restored.ingestClaude(await feed.read())
        #expect(restored.data == desk.data)
    }

    @Test func openingAnEmptySessionDoesNotImportIt() async throws {
        var empty = chat
        empty["completedTurns"] = 0
        empty["lastTurnEdgeAt"] = nil
        try save(empty, to: chatFile)
        desk.ingestClaude(await feed.read())
        #expect(desk.data.tasks[id] == nil)
        try save(process("busy"), to: processFile)
        let sent = try await update()
        #expect(sent.lastPromptAt == 40)
    }

    @Test func focusDoesNotResurfaceOrReorder() async throws {
        try save(chat, to: chatFile)
        let row = try await update()
        desk.archive([id])
        var reopened = chat
        reopened["latestUserFrameAt"] = 75000
        reopened["lastActivityAt"] = 75001
        reopened["title"] = "Reopened"
        try save(reopened, to: chatFile)
        var idle = process("idle")
        idle["promptedAt"] = nil
        try save(idle, to: processFile)
        let again = try await update()
        #expect(again.title == "Reopened" && again.recency == row.recency)
        #expect(desk.data.done[id] != nil && desk.ageStamp(again) == 25)
        reopened["lastTurnEdgeAt"] = 85000
        try save(reopened, to: chatFile)
        let followup = try await update()
        #expect(followup.recency == 75 && desk.data.done[id] == nil)
    }

    @Test func liveStatusIndependentOfCodex() async throws {
        try save(chat, to: chatFile)
        desk.codexRunning = false
        desk.online = false
        try save(process("busy"), to: processFile)
        let running = try await update()
        #expect(desk.phase(running) == .running && running.lastPromptAt == 40)
        #expect(desk.checkmark(running) == .hidden)
        for (reason, expected) in [("permission prompt", Phase.attention), ("input needed", .input)] {
            var waiting = process("waiting", waiting: reason)
            waiting["hostSessionId"] = nil
            try save(waiting, to: processFile)
            let row = try await update()
            #expect(desk.phase(row) == expected)
            #expect(desk.summary(TaskBlock(items: [row])) == expected)
        }
        desk.archive([id])
        try FileManager.default.removeItem(at: processFile)
        let lost = try await update()
        #expect(desk.phase(lost) == .unknown && desk.checkmark(lost) == .hidden)
        var done = chat
        done["lastTurnEdgeAt"] = 50000
        done["latestUserFrameAt"] = 40009
        try save(done, to: chatFile)
        let finished = try await update()
        #expect(desk.phase(finished) == .finished && finished.lastPromptAt == 40)
        #expect(desk.data.done[id] != nil, "Finishing an archived turn doesn't restore it")
        done["lastTurnCutShort"] = true
        try save(done, to: chatFile)
        let interrupted = try await update()
        #expect(desk.phase(interrupted) == .stopped)
    }

    @Test func ignoresUnrelatedRecordsAndSurvivesPartialWrites() async throws {
        try save(chat, to: chatFile)
        try save(chat, to: chatFile.deletingLastPathComponent().appending(path: "scheduled.json"))
        var unrelated = process("busy")
        unrelated["entrypoint"] = "cli"
        try save(unrelated, to: processFile)
        let first = try await update()
        #expect(desk.phase(first) == .finished)
        try Data("{".utf8).write(to: chatFile)
        let partial = await feed.read()
        #expect(partial.chats.count == 1 && partial.processes.isEmpty)
        var archived = chat
        archived["isArchived"] = true
        try save(archived, to: chatFile)
        desk.ingestClaude(await feed.read())
        #expect(desk.blocks().isEmpty)
        try save(chat, to: chatFile)
        desk.ingestClaude(await feed.read())
        #expect(desk.blocks().count == 1)
        try FileManager.default.removeItem(at: chatFile)
        desk.ingestClaude(await feed.read())
        #expect(desk.blocks().isEmpty)
    }

    @Test func filesystemUpdatesWithoutRefresh() async throws {
        try save(process("busy"), to: processFile)
        var started = false
        let monitor = ClaudeMonitor(feed: feed) { [desk] snapshot in
            desk.ingestClaude(snapshot)
            started = true
        }
        monitor.start(latency: 0.01)
        try await monitor.waitFor("initial snapshot") { started }
        try save(chat, to: chatFile)
        try await monitor.waitFor("new chat") { desk.data.tasks[id] != nil }
        let row = try #require(desk.data.tasks[id])
        #expect(desk.phase(row) == .running)
        try save(process("waiting", waiting: "permission prompt"), to: processFile, atomic: false)
        try await monitor.waitFor("in-place session update") { desk.phase(row) == .attention }
        try FileManager.default.removeItem(at: processFile)
        try await monitor.waitFor("session removal") { desk.phase(row) != .attention }

        // Simulate a process exiting without removing its busy file.
        let worker = Process()
        worker.executableURL = URL(fileURLWithPath: "/bin/cat")
        let input = Pipe()
        worker.standardInput = input
        try worker.run()
        defer { try? input.fileHandleForWriting.close() }
        var busy = process("busy")
        busy["pid"] = worker.processIdentifier
        try save(busy, to: feed.sessions.appending(path: "\(worker.processIdentifier).json"))
        try await monitor.waitFor("new session") { desk.phase(row) == .running }
        try input.fileHandleForWriting.close()
        try await monitor.waitFor("process exit") { desk.phase(row) != .running }
    }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["THREAD_BOARD_CLAUDE_LIVE_TESTS"] == "1"))
func claudeLocalHistory() async throws {
    let snapshot = await ClaudeFeed().read()
    try #require(snapshot.chats.contains { $0.isArchived != true })
    #expect(snapshot.chats.contains { snapshot.process(for: $0) != nil }, "Open a local Code chat in Claude Desktop")
}
