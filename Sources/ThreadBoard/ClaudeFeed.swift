import Foundation

// Only decode metadata. The same files can also contain prompt and tool data.
struct ClaudeChat: Decodable {
    let sessionId: String
    let cliSessionId: String?
    let title: String?
    let cwd: String
    let originCwd: String?
    let isArchived: Bool?
    let createdAt: Int64
    let latestUserFrameAt: Int64?
    let lastTurnEdgeAt: Int64?
    let completedTurns: Int?
    let lastTurnCutShort: Bool?

    func entry(previous: Entry?, process: ClaudeProcess?) -> Entry? {
        let created = Double(createdAt) / 1000
        let end = lastTurnEdgeAt.map { Double($0) / 1000 }
        let name = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let short = String(name.prefix(100).prefix { !$0.isNewline })
        let folder = originCwd.flatMap { $0.hasPrefix("/") ? $0 : nil } ?? cwd
        var row = Entry(
            id: sessionId, title: short.isEmpty ? "Chat · " + sessionId.suffix(6) : short,
            path: folder, updated: end ?? created, lastPromptAt: previous?.lastPromptAt ?? created)

        // Reopening Desktop can advance both lastActivityAt and latestUserFrameAt.
        // Only use a frame bounded by a *new* turn end to backfill a missed send.
        // A live promptedAt is more precise and survives the process going away.
        if let prompt = process?.promptedAt, prompt > 0 {
            row.notePrompt(Double(prompt) / 1000)
        } else if let frame = latestUserFrameAt, let edge = lastTurnEdgeAt, frame <= edge,
                  row.updated > (previous?.updated ?? 0),
                  (previous?.lastPromptAt ?? 0) <= (previous?.updated ?? 0) {
            row.notePrompt(Double(frame) / 1000)
        }

        // Desktop can create a session before the first prompt. Only fall
        // back to its creation time when a turn was recorded.
        let hasTurn = lastTurnCutShort == true || (completedTurns ?? 0) > 0
        guard hasTurn || row.recency > created || (process?.promptedAt ?? 0) > 0 else { return nil }

        // An idle or terminated process alone is not evidence of a reply.
        if hasTurn, let edge = lastTurnEdgeAt, let end, end >= row.recency {
            row.activity = Activity(
                turn: String(edge), event: lastTurnCutShort == true ? "interrupted" : "completed", time: end)
        }
        return row
    }
}

struct ClaudeProcess: Decodable {
    let pid: Int32
    let entrypoint: String
    let hostSessionId: String?
    let sessionId: String
    let promptedAt: Int64?
    let statusUpdatedAt: Int64?
    let status: String?
    let waitingFor: String?

    var phase: Phase? {
        switch status {
        case "busy": return .running
        case "waiting":
            return waitingFor == "permission prompt" || waitingFor == "sandbox request" ? .attention : .input
        default: return nil
        }
    }
}

struct ClaudeSnapshot {
    var chats: [ClaudeChat]
    var processes: [String: ClaudeProcess]
    var titles: [String: String] = [:]
    var promptTimes: [String: Double] = [:]

    func process(for chat: ClaudeChat) -> ClaudeProcess? {
        if let process = processes[chat.sessionId] { return process }
        return chat.cliSessionId.flatMap { processes[$0] }
    }
}

// Reuse decoded records across filesystem events so one status change
// doesn't require rereading the entire history.
actor ClaudeFeed {
    enum Source: CaseIterable { case history, sessions, navigation, messages }
    nonisolated let history: URL
    nonisolated let sessions: URL
    nonisolated let navigation: URL
    nonisolated let messages: URL
    private var titles = [String: String]()
    private var reader = ClaudeMessages()
    private var cached = [URL: (stamp: Date, chat: ClaudeChat)]()

    init(root: URL = home) {
        history = root.appending(path: "Library/Application Support/Claude/claude-code-sessions")
        sessions = root.appending(path: ".claude/sessions")
        navigation = root.appending(path: "Library/Application Support/Claude/Session Storage")
        messages = root.appending(path: "Library/Application Support/Claude/IndexedDB/https_claude.ai_0.indexeddb.leveldb")
    }

    private func files(in directory: URL, folders: Bool = false) -> [URL] {
        let key: URLResourceKey = folders ? .isDirectoryKey : .isRegularFileKey
        let urls = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [key, .isSymbolicLinkKey, .contentModificationDateKey],
            options: .skipsHiddenFiles)
        return (urls ?? []).filter { url in
            guard folders || url.pathExtension == "json",
                  let info = try? url.resourceValues(forKeys: [key, .isSymbolicLinkKey]),
                  info.isSymbolicLink != true else { return false }
            return folders ? info.isDirectory == true : info.isRegularFile == true
        }
    }

    private func readHistory() {
        var next = [URL: (stamp: Date, chat: ClaudeChat)]()
        let accounts = files(in: history, folders: true).flatMap { files(in: $0, folders: true) }
        for directory in accounts {
            for url in files(in: directory) {
                let id = url.deletingPathExtension().lastPathComponent
                guard id.hasPrefix("local_"), UUID(uuidString: String(id.dropFirst(6))) != nil,
                      let stamp = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                else { continue }
                next[url] = cached[url]
                guard cached[url]?.stamp != stamp,
                      let data = try? Data(contentsOf: url),
                      let chat = try? JSONDecoder().decode(ClaudeChat.self, from: data),
                      chat.sessionId == id, chat.createdAt > 0, chat.cwd.hasPrefix("/") else { continue }
                next[url] = (stamp, chat)
            }
        }
        cached = next
    }

    func read(_ changes: Set<Source> = Set(Source.allCases)) -> ClaudeSnapshot {
        if changes.contains(.history) { readHistory() }
        var processes = [String: ClaudeProcess]()
        for url in files(in: sessions) {
            guard let pid = Int32(url.deletingPathExtension().lastPathComponent), pid > 0,
                  let data = try? Data(contentsOf: url),
                  let process = try? JSONDecoder().decode(ClaudeProcess.self, from: data),
                  process.pid == pid, process.entrypoint == "claude-desktop",
                  kill(pid, 0) == 0 || errno == EPERM else { continue }
            let key = process.hostSessionId ?? process.sessionId
            if let old = processes[key], (old.statusUpdatedAt ?? 0) > (process.statusUpdatedAt ?? 0) { continue }
            processes[key] = process
        }
        var snapshot = ClaudeSnapshot(chats: cached.values.map(\.chat), processes: processes)
        if changes.contains(.navigation) { titles = ClaudeNavigation.read(in: navigation) }
        if changes.contains(.messages) {
            snapshot.promptTimes = reader.read(in: messages, includeTables: changes.contains(.history))
        }
        if changes.contains(.navigation) || !snapshot.promptTimes.isEmpty { snapshot.titles = titles }
        return snapshot
    }
}
