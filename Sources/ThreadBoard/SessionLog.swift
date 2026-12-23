import Foundation

enum SessionLog {
    static func open(_ file: URL) -> FileHandle? {
        let root = home.appendingPathComponent(".codex/sessions").resolvingSymlinksInPath().path + "/"
        let url = file.resolvingSymlinksInPath()
        guard url.path.hasPrefix(root), url.pathExtension == "jsonl",
              (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { return nil }
        return try? FileHandle(forReadingFrom: url)
    }

    // Start with a bounded tail. Leave a partial last record for the next write.
    static func read(_ handle: FileHandle, offset: inout UInt64) throws -> Data? {
        let size = try handle.seekToEnd()
        if size < offset { offset = 0 }
        let start = max(offset, size - min(size, 4 * 1024 * 1024))
        guard start < size else { return nil }
        try handle.seek(toOffset: start)
        guard let data = try handle.read(upToCount: Int(size - start)),
              let end = data.lastIndex(of: 10) else { return nil }
        offset = start + UInt64(end + 1)
        return data[...end]
    }
}

struct PendingRequests: Equatable {
    let turn: String
    let question: Bool
    let reviewAt: Double?
}

struct RequestReader {
    let thread, turn: String
    private var inTurn = false
    private var question = false
    private var computerCalls = [String: Double]()

    init(thread: String, turn: String) {
        self.thread = thread
        self.turn = turn
    }

    var pending: PendingRequests? {
        guard question || !computerCalls.isEmpty else { return nil }
        return PendingRequests(turn: turn, question: question, reviewAt: computerCalls.values.min())
    }

    // Skip message text, tool arguments, results and answers.
    private struct Event: Decodable {
        struct Payload: Decodable {
            struct Item: Decodable {
                struct Question: Decodable {}
                let type: String
                let id, server: String?
                let questions: [Question]?
            }
            let type, thread_id, turn_id: String?
            let namespace, name, call_id: String?
            let item: Item?
        }
        let type: String
        let timestamp: String?
        let payload: Payload
    }

    // A computer use prompt can block a call without a PermissionRequest hook.
    // The response items have no turn ID, so follow the surrounding turn records
    // across writes. A "completed" function_call means the model finished
    // writing the arguments. The tool can still be waiting for permission.
    mutating func consume(_ data: Data) {
        let decoder = JSONDecoder()
        let iso = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        var start = data.startIndex
        while start < data.endIndex {
            let end = data[start...].firstIndex(of: 10) ?? data.endIndex
            let line = data[start..<end]
            start = end + 1
            let prefix = line.prefix(256)
            guard Self.markers.contains(where: { prefix.range(of: $0) != nil }),
                  let event = try? decoder.decode(Event.self, from: line) else { continue }
            let p = event.payload
            guard p.thread_id == nil || p.thread_id == thread else { continue }
            switch (event.type, p.type) {
            case ("event_msg", "task_started"), ("turn_context", _):
                inTurn = p.turn_id == turn
                if !inTurn {
                    computerCalls.removeAll()
                    question = false
                }
            case ("event_msg", "task_complete"), ("event_msg", "turn_aborted"):
                if p.turn_id == turn {
                    inTurn = false
                    computerCalls.removeAll()
                    question = false
                }
            case ("event_msg", "item_completed"):
                guard p.thread_id == thread, p.turn_id == turn, let item = p.item else { continue }
                inTurn = true
                if item.type == "UserMessage" { question = false }
                if item.type == "AgentMessage", item.questions?.isEmpty == false { question = true }
                if item.type == "McpToolCall", item.server == "cua_repl", let id = item.id {
                    computerCalls[id] = nil
                }
            case ("response_item", "function_call"):
                guard inTurn, p.namespace == "mcp__cua_repl", p.name == "js",
                      let id = p.call_id, let stamp = event.timestamp,
                      let date = (try? iso.parse(stamp)) ?? (try? Date.ISO8601FormatStyle().parse(stamp)) else { continue }
                computerCalls[id] = date.timeIntervalSince1970 + Activity.approvalDelay
            case ("response_item", "function_call_output"):
                if let id = p.call_id { computerCalls[id] = nil }
            default: break
            }
        }
    }

    private static let markers = [
        "item_completed", "task_started", "task_complete", "turn_aborted",
        "turn_context", "function_call", "function_call_output"
    ].map { Data("\"\($0)\"".utf8) }
}

struct WatchedTurn: Equatable {
    let turn: String
    let file: URL

    static func updates(for turns: [String: Self]) -> AsyncStream<[String: PendingRequests]> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { stream in
            let queue = DispatchQueue(label: "local.agentdesk.requests", qos: .utility)
            var pending = [String: PendingRequests]()
            stream.yield(pending)
            let sources = turns.compactMap { id, turn -> DispatchSourceFileSystemObject? in
                guard let handle = SessionLog.open(turn.file) else { return nil }
                let source = DispatchSource.makeFileSystemObjectSource(
                    fileDescriptor: handle.fileDescriptor, eventMask: [.write, .extend], queue: queue)
                var offset: UInt64 = 0
                var reader = RequestReader(thread: id, turn: turn.turn)
                func read() {
                    let previous = offset
                    guard let data = try? SessionLog.read(handle, offset: &offset) else { return }
                    if previous + UInt64(data.count) != offset {
                        reader = RequestReader(thread: id, turn: turn.turn)
                    }
                    reader.consume(data)
                    let updated = reader.pending
                    guard pending[id] != updated else { return }
                    pending[id] = updated
                    stream.yield(pending)
                }
                source.setRegistrationHandler(handler: read)
                source.setEventHandler(handler: read)
                source.setCancelHandler { try? handle.close() }
                source.resume()
                return source
            }
            stream.onTermination = { _ in sources.forEach { $0.cancel() } }
        }
    }
}
