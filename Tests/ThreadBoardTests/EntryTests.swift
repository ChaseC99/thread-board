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
        #expect(a.status(true, 6, questionTurn: "1") == .input, "a question takes priority over a permission check")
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
        var a = Entry(id: UUID().uuidString, title: "One", path: "/a/A", updated: 1)
        a.accept(.init(turn: "1", event: "UserPromptSubmit", time: 2))
        func page(_ rows: String) throws -> QuestionPage {
            try JSONDecoder().decode(QuestionPage.self, from: Data("{\"data\":[\(rows)]}".utf8))
        }
        let card =
            #"{"turnId":"1","item":{"id":"card","type":"agentMessage","delivery":"async","questions":[{"title":"Choose","options":["A","B"]}]}}"#
        let reply = #"{"turnId":"1","item":{"id":"reply","type":"userMessage","content":[{"type":"text","text":"A"}]}}"#
        let work = #"{"turnId":"1","item":{"id":"work","type":"commandExecution"}}"#
        let message =
            #"{"turnId":"1","item":{"id":"message","type":"agentMessage","text":"Continue?","questions":null}}"#
        let otherTurn = #"{"turnId":"2","item":{"id":"other","type":"userMessage"}}"#
        var cursor = QuestionCursor(turn: "1")
        cursor.apply(try page(message))
        #expect(!cursor.waiting, "ordinary text does not trigger a hand")
        cursor.apply(try page(card + "," + work))
        #expect(cursor.waiting && cursor.lastID == "work", "question stays visible while tools run")
        cursor.apply(try page(otherTurn))
        cursor.apply(try page(""))
        #expect(cursor.waiting && cursor.lastID == "work", "other turns and empty polls cannot clear a card")
        #expect(a.status(true, 6, questionTurn: cursor.turn) == .input, "immediate question hand")
        #expect(a.status(true, 6, questionTurn: "old") == .running, "late question from old turn ignored")
        #expect(a.status(false, 6, questionTurn: cursor.turn) == .unknown, "offline hides question")
        var done = a
        done.accept(.init(turn: "1", event: "Stop", time: 8))
        #expect(done.status(true, 9, questionTurn: cursor.turn) == .finished, "completion wins over late input status")
        cursor.apply(try page(reply))
        #expect(!cursor.waiting, "reply clears the hand")
        var reopened = QuestionCursor(turn: "1")
        reopened.apply(try page(reply + "," + work + "," + card))
        #expect(!reopened.waiting && reopened.lastID == "reply", "newest-first history does not revive answered cards")
        reopened.apply(try page(card))
        #expect(reopened.waiting, "another card raises the hand again")
    }

    @Test func resurfacingAndPersistence() throws {
        var a = Entry(id: UUID().uuidString, title: "One", path: "/a/A", updated: 1)
        let other = Entry(
            id: UUID().uuidString, title: "Two", path: "/b/B", updated: 1,
            activity: .init(turn: "1", event: "completed", time: 10), lastPromptAt: 8)
        a.accept(.init(turn: "1", event: "UserPromptSubmit", time: 2))
        a.accept(.init(turn: "1", event: "Stop", time: 9))
        var db = StateFile()
        db.ingest(a)
        db.done[a.id] = "1"
        db.ingest(a)
        #expect(db.done[a.id] != nil, "same turn")
        a.accept(.init(turn: "2", event: "UserPromptSubmit", time: 10))
        db.ingest(a)
        #expect(db.done.isEmpty, "restore")
        db.resurface = false
        db.done[a.id] = "2"
        a.accept(.init(turn: "3", event: "Interrupt", time: 100))
        db.ingest(a)
        #expect(db.done[a.id] != nil && a.status(true, 110) == .stopped, "interrupt")
        db.aliases[a.id] = "Test"
        db.groups = [Folder(name: "Both")]
        db.ingest(other)
        let json = try JSONEncoder().encode(db)
        let restored = try JSONDecoder().decode(StateFile.self, from: json)
        #expect(restored == db, "persistence")
        #expect(a.url.absoluteString == "codex://threads/" + a.id, "link")
    }
}
