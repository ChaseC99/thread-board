import Foundation
import Testing

@testable import ThreadBoard

struct EntryTests {
    @Test func promptAndApprovalStatus() {
        var a = Entry(id: UUID().uuidString, title: "One", path: "/a/A", updated: 1)
        #expect(a.status(true, 10) == .unknown, "empty")
        a.accept(.init(turn: "1", event: "UserPromptSubmit", time: 2))
        #expect(a.status(true, 6) == .running, "running")
        #expect(a.status(false, 6) == .unknown, "disconnected")
        #expect(a.status(true, 950) == .unknown, "stale")
        a.accept(.init(turn: "1", event: "PermissionRequest", time: 5))
        let question = PendingRequests(turn: "1", question: true, reviewAt: nil)
        #expect(a.status(true, 6, pending: question) == .input, "a question takes priority over a permission check")
        let showAt = 5 + Activity.approvalDelay
        #expect(a.status(true, showAt - 0.01) == .running, "keep spinner during automatic review")
        #expect(a.status(true, showAt) == .attention, "unresolved approval")
        #expect(a.status(false, showAt) == .unknown, "no approval while offline")
        #expect(a.status(true, 360) == .unknown, "expiry")
        var automatic = a
        automatic.accept(.init(turn: "1", event: "PreModelRequest", time: 14))
        #expect(automatic.status(true, showAt) == .running, "resumed activity cancels pending approval")
        automatic.accept(.init(turn: "1", event: "PermissionRequest", time: 5))
        #expect(automatic.activity?.event == "PreModelRequest", "old permission event cannot reappear")
        automatic.accept(.init(turn: "1", event: "PermissionRequest", time: 15))
        #expect(automatic.status(true, showAt) == .running, "new request gets its own delay")
        automatic.accept(.init(turn: "1", event: "Interrupt", time: 16))
        #expect(automatic.status(true, 40) == .stopped, "interrupt cancels approval")
        a.accept(.init(turn: "1", event: "Stop", time: 9))
        a.accept(.init(turn: "1", event: "PermissionRequest", time: 8))
        #expect(a.status(true, showAt) == .finished, "stop cancels approval")
        a.accept(.init(turn: "1", event: "inProgress", time: 2))
        #expect(a.status(true, 10) == .finished, "history race")
        #expect(a.lastPromptAt == 2, "approval and completion preserve the submission time")
    }

    @Test func questionCards() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        var reader = RequestReader(thread: "a", turn: "1")
        func row(_ item: String, turn: String = "1") -> String {
            #"{"type":"event_msg","payload":{"type":"item_completed","thread_id":"a","turn_id":"\#(turn)","item":\#(item)}}"# + "\n"
        }
        let card = row(#"{"type":"AgentMessage","questions":[{"title":"Choose"}]}"#)
        let work = row(#"{"type":"CommandExecution"}"#)
        let text = row(#"{"type":"AgentMessage","content":"Continue?"}"#)
        let reply = #"{"type":"UserMessage"}"#
        let initial = card + work + text + row(reply, turn: "2")
        reader.consume(Data(text.utf8))
        #expect(reader.pending == nil)
        var other = RequestReader(thread: "other", turn: "1")
        other.consume(Data(initial.utf8))
        #expect(other.pending == nil)
        reader.consume(Data((initial + row(reply)).utf8))
        #expect(reader.pending == nil)

        try Data((initial + row(reply).dropLast()).utf8).write(to: file)
        let handle = try FileHandle(forUpdating: file)
        defer { try? handle.close() }
        var offset: UInt64 = 0
        let first = try #require(SessionLog.read(handle, offset: &offset))
        reader.consume(first)
        #expect(reader.pending?.question == true)
        let incomplete = try SessionLog.read(handle, offset: &offset)
        #expect(incomplete == nil)
        try handle.write(contentsOf: Data("\n".utf8))
        let next = try #require(SessionLog.read(handle, offset: &offset))
        #expect(String(decoding: next, as: UTF8.self) == row(reply))
        reader.consume(next)
        #expect(reader.pending == nil)
    }

    @Test func computerUseRequests() throws {
        var reader = RequestReader(thread: "a", turn: "1")
        let start = #"{"type":"event_msg","payload":{"type":"task_started","turn_id":"1"}}"# + "\n"
        let call = #"{"timestamp":"1970-01-01T00:01:20.250Z","type":"response_item","payload":{"type":"function_call","status":"completed","name":"js","namespace":"mcp__cua_repl","call_id":"c"}}"# + "\n"
        let result = #"{"type":"response_item","payload":{"type":"function_call_output","call_id":"c"}}"# + "\n"
        let card = #"{"type":"event_msg","payload":{"type":"item_completed","thread_id":"a","turn_id":"1","item":{"type":"AgentMessage","questions":[{}]}}}"# + "\n"
        let failed = #"{"type":"event_msg","payload":{"type":"item_completed","thread_id":"a","turn_id":"1","item":{"type":"McpToolCall","server":"cua_repl","id":"c","status":"failed"}}}"# + "\n"
        reader.consume(Data((start + call + result).utf8))
        #expect(reader.pending == nil, "already resolved on initial read")
        reader.consume(Data(call.replacingOccurrences(of: "cua_repl", with: "node_repl").utf8))
        #expect(reader.pending == nil, "other tools do not raise the hand")
        reader.consume(Data(call.utf8))
        reader.consume(Data(result.replacingOccurrences(of: #""c""#, with: #""different""#).utf8))
        let pending = try #require(reader.pending)
        let ready = 80.25 + Activity.approvalDelay
        #expect(pending.reviewAt == ready)
        var entry = Entry(id: "a", title: "Example", path: "/a", updated: 70)
        entry.accept(.init(turn: "1", event: "PreModelRequest", time: 70))
        #expect(entry.status(true, ready - 0.01, pending: pending) == .running)
        #expect(entry.status(true, ready, pending: pending) == .attention)
        #expect(entry.status(false, ready, pending: pending) == .unknown)
        reader.consume(Data(card.utf8))
        #expect(entry.status(true, ready, pending: reader.pending) == .input)
        reader.consume(Data(failed.utf8))
        #expect(reader.pending?.question == true && reader.pending?.reviewAt == nil)
        entry.accept(.init(turn: "1", event: "Stop", time: 95))
        #expect(entry.status(true, 100, pending: pending) == .finished)
        entry.accept(.init(turn: "2", event: "UserPromptSubmit", time: 101))
        #expect(entry.status(true, 102, pending: pending) == .running)

        var next = RequestReader(thread: "a", turn: "2")
        next.consume(Data((start + call).utf8))
        #expect(next.pending == nil, "ignore a call from an earlier turn")
        next.consume(Data((#"{"type":"turn_context","payload":{"turn_id":"2"}}"# + "\n" + call).utf8))
        #expect(next.pending?.reviewAt == ready)
        let second = call.replacingOccurrences(of: #""c""#, with: #""d""#)
            .replacingOccurrences(of: "20.250", with: "21.250")
        next.consume(Data(second.utf8))
        next.consume(Data(result.utf8))
        #expect(next.pending?.reviewAt == ready + 1, "each call has its own delay")
        next.consume(Data(#"{"type":"event_msg","payload":{"type":"turn_aborted","turn_id":"2"}}"#.utf8))
        #expect(next.pending == nil, "interrupted calls can lack a tool result")
    }

    @Test func reuseOnlyUnchangedFinalTurns() {
        var chat = Entry(id: "one", title: "One", path: "/a", updated: 8, lastPromptAt: 4)
        chat.activity = Activity(turn: "1", event: "completed", time: 8)
        #expect(chat.canReuseTurn(updated: 8, recency: 4))
        #expect(!chat.canReuseTurn(updated: 9, recency: 4))
        #expect(!chat.canReuseTurn(updated: 8, recency: 5))
        chat.activity?.event = "unconfirmed"
        #expect(!chat.canReuseTurn(updated: 8, recency: 4))
    }

    @Test func restoreOnNewTurn() {
        var entry = Entry(id: "one", title: "One", path: "/a", updated: 1)
        var db = StateFile()
        db.done[entry.id] = "1"
        entry.accept(.init(turn: "2", event: "Interrupt", time: 10))
        db.resurface = false
        db.ingest(entry)
        #expect(db.done[entry.id] != nil)
        db.resurface = true
        db.ingest(entry)
        #expect(db.done.isEmpty)
    }
}
