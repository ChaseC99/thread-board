import Foundation
import Testing

@testable import ThreadBoard

@MainActor
final class BoardTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let board: Desk
    private let other = Entry(
        id: UUID().uuidString, title: "Two", path: "/b/B", updated: 1,
        activity: .init(turn: "1", event: "completed", time: 10), lastPromptAt: 8)

    init() {
        board = Desk(support: root)
        board.online = true
        board.now = 100
    }

    deinit {
        board.timer?.invalidate()
        board.pulse?.invalidate()
        board.discovery?.cancel()
        board.reconcile?.cancel()
        try? FileManager.default.removeItem(at: root)
    }

    @Test func projectFolders() {
        let codexRoot = URL.documentsDirectory.appendingPathComponent("Codex").path
        func chat(_ path: String) -> Entry {
            Entry(id: UUID().uuidString, title: "Example", path: path, updated: 1)
        }
        let loose = chat(codexRoot + "/2026-12-23/are")
        let project = chat("/work/2026-12-23/are")
        #expect(loose.project == nil && chat(codexRoot + "/2026-12-22/peo/").project == nil, "dated Codex chat folders")
        #expect(chat(codexRoot + "/2026-12-22/longer-name").project == nil, "chat folder length is irrelevant")
        #expect(chat(codexRoot + "/work/peo").project == "peo", "ordinary folder inside Codex")
        #expect(chat(loose.path + "/repo").project == "repo", "nested project inside a chat folder")
        board.data.ingest(loose)
        #expect(board.data.projectNames.isEmpty, "no generated folders in project settings")
        board.data.ingest(project)
        board.data.projects["are"] = "Real project"
        #expect(
            board.project(loose) == nil && board.project(project) == "Real project", "aliases only apply to projects")
        board.data.hidden = ["are"]
        #expect(board.blocks().map(\.id) == [loose.id], "a hidden project cannot hide a chat with the same folder name")
    }

    @Test func groupOrderingAndSearch() {
        let first = Entry(
            id: UUID().uuidString, title: "One", path: "/a/A", updated: 1,
            activity: .init(turn: "3", event: "Interrupt", time: 100), lastPromptAt: 10)
        let group = Folder(name: "Both")
        board.data.ingest(first)
        board.data.ingest(other)
        board.data.done[first.id] = "2"
        board.data.aliases[first.id] = "Test"
        board.data.groups = [group]
        board.move([first.id, other.id], group.id)
        #expect(board.blocks(menu: true).first?.group == nil, "single")
        board.data.done = [:]
        #expect(board.blocks(menu: true).first?.items.count == 2, "group")
        board.query = "test"
        #expect(board.blocks().first?.items.count == 1, "alias search")
        board.query = ""
        board.data.hidden = ["A"]
        #expect(board.blocks().first?.items.first?.id == other.id, "filter")
        board.data.hidden = []
        var earlier = other
        for event in ["PreModelRequest", "PermissionRequest", "Stop", "Interrupt"] {
            earlier.accept(Activity(turn: "t", event: event, time: 100))
            board.data.ingest(earlier)
            #expect(board.blocks().first?.items.map(\.id) == [first.id, other.id], "group order through \(event)")
            #expect(
                board.blocks(newestLast: true).first?.items.map(\.id) == [other.id, first.id],
                "narrow group order through \(event)")
        }
        board.move([other.id], nil)
        #expect(board.blocks().map(\.id) == [group.id, other.id], "group placed by latest prompt")
        #expect(board.blocks(menu: true).map(\.id) == [first.id, other.id], "menu order")
        earlier.accept(Activity(turn: "t", event: "UserPromptSubmit", time: 101))
        board.data.ingest(earlier)
        #expect(board.blocks(menu: true).map(\.id) == [other.id, first.id], "follow-up moves thread first")
        #expect(
            board.blocks(newestLast: true).last?.id == other.id,
            "follow-up moves thread to the bottom of the narrow board")
        board.data.ingest(other)
        #expect(board.data.tasks[other.id]?.lastPromptAt == 101, "older history cannot undo a send")
        var finished = first
        finished.activity = Activity(turn: "new", event: "completed", time: 125)
        finished.accept(Activity(turn: "new", event: "Stop", time: 124, promptAt: 110))
        #expect(
            finished.lastPromptAt == 110 && finished.activity?.event == "completed", "coalesced hooks after completion")
        board.data.ingest(finished)
        #expect(board.blocks().first?.group == group, "newest group first")
        var missing = other
        missing.lastPromptAt = nil
        missing.updated = 200
        board.data.ingest(missing)
        #expect(board.blocks(menu: true).map(\.id) == [first.id, other.id], "missing prompt time on refresh")
        var tied = other
        tied.lastPromptAt = 110
        board.data.ingest(tied)
        #expect(board.blocks(menu: true).map(\.id) == [first.id, other.id].sorted(), "stable order for tied sends")
    }

    @Test func openedCheckmarks() throws {
        var recent = other
        #expect(recent.showCheck(at: 11), "read tasks still show")
        #expect(recent.showCheck(at: 3609.99), "recent")
        #expect(!recent.showCheck(at: 3610), "one hour cutoff")
        board.now = 11
        board.data.ingest(recent)
        #expect(board.checkmark(recent) == .unopened, "green on completion")
        board.open(recent, using: { _ in false })
        #expect(!board.isCurrent(recent), "a failed open does not highlight a chat")
        #expect(board.checkmark(recent) == .unopened, "failed launch keeps check green")
        board.open(recent, using: { $0 == recent.url })
        #expect(board.checkmark(recent) == .opened, "gray after successful launch")
        let openedState = try JSONEncoder().encode(board.data)
        board.data = try JSONDecoder().decode(StateFile.self, from: openedState)
        var fromHistory = recent
        fromHistory.activity = Activity(turn: "1", event: "Stop", time: 10.5)
        board.data.ingest(fromHistory)
        #expect(board.checkmark(fromHistory) == .opened, "opening survives relaunch and history reconciliation")
        var second = recent
        second.id = UUID().uuidString
        board.data.ingest(second)
        let pair = TaskBlock(group: nil, items: [recent, second])
        #expect(board.checkmark(pair) == .unopened, "one unseen response keeps group green")
        board.open(second, using: { _ in true })
        #expect(board.checkmark(pair) == .opened, "group turns gray after all are opened")
        var nextTurn = recent
        nextTurn.activity = Activity(turn: "2", event: "PreModelRequest", time: 11)
        board.data.ingest(nextTurn)
        board.open(nextTurn, at: 11, using: { _ in true })
        #expect(
            board.isCurrent(nextTurn) && !board.isCurrent(second),
            "highlight follows the last opened chat even while running")
        nextTurn.activity = Activity(turn: "2", event: "Stop", time: 12)
        board.ingest([nextTurn])
        board.now = 13
        #expect(board.checkmark(nextTurn) == .opened, "a running chat finishes gray while current")
        board.now = 3612
        #expect(board.checkmark(pair) == .hidden && board.checkmark(nextTurn) == .hidden, "both check colors expire")
        board.now = 13
        board.archive([recent.id])
        #expect(board.checkmark(recent) == .hidden, "dismissed")
        recent.activity = Activity(turn: "2", event: "unconfirmed", time: 11)
        recent.accept(Activity(turn: "2", event: "PreModelRequest", time: 12))
        #expect(recent.status(true, 13) == .running, "active despite missing end")
        recent.accept(Activity(turn: "2", event: "Stop", time: 14))
        #expect(recent.showCheck(at: 15), "stopped normally")
        board.online = false
        #expect(board.checkmark(second) == .hidden, "offline")
    }

    @Test func currentChatAndLiveEvents() throws {
        let recent = other
        var second = recent
        second.id = UUID().uuidString
        let events = root.appendingPathComponent("Events")
        try FileManager.default.createDirectory(at: events, withIntermediateDirectories: true)
        board.now = 50
        board.ingest([recent, second])
        board.open(recent, at: 12, using: { _ in true })
        var current = recent
        var elsewhere = second
        current.accept(.init(turn: "follow-up", event: "UserPromptSubmit", time: 13))
        board.ingest([current])
        elsewhere.accept(.init(turn: "old", event: "Stop", time: 14, promptAt: 11))
        board.ingest([elsewhere])
        board.open(elsewhere, at: 15, using: { _ in false })
        #expect(
            board.isCurrent(current) && !board.isCurrent(elsewhere),
            "same-chat sends, stale hooks and failed launches preserve the highlight")
        current.accept(.init(turn: "follow-up", event: "Stop", time: 16, promptAt: 13))
        board.ingest([current])
        #expect(
            board.checkmark(current) == .opened,
            "same-chat sends, delayed events and failed launches keep the current chat")
        #expect(board.checkmark(elsewhere) == .unopened, "background replies stay green")
        elsewhere.accept(.init(turn: "new", event: "UserPromptSubmit", time: 17))
        board.ingest([elsewhere])
        #expect(!board.isCurrent(current) && !board.isCurrent(elsewhere), "sending elsewhere clears the highlight")
        #expect(board.checkmark(current) == .opened, "sending elsewhere preserves earlier gray replies")
        current.accept(.init(turn: "later", event: "Stop", time: 19, promptAt: 18))
        elsewhere.accept(.init(turn: "new", event: "Stop", time: 20))
        board.ingest([current, elsewhere])
        #expect(
            board.checkmark(current) == .unopened && board.checkmark(elsewhere) == .unopened,
            "sending elsewhere clears focus without picking a new chat")

        board.open(current, at: 21, using: { _ in true })
        board.open(elsewhere, at: 22, using: { _ in true })
        current.activity = .init(turn: "background", event: "completed", time: 23)
        elsewhere.activity = .init(turn: "history", event: "completed", time: 24)
        board.ingest([current, elsewhere])
        #expect(
            board.checkmark(current) == .unopened && board.checkmark(elsewhere) == .opened,
            "only the last successful click gets gray history replies")
        current.accept(.init(turn: "another", event: "Stop", time: 27, promptAt: 25))
        elsewhere.activity = .init(turn: "late", event: "completed", time: 26)
        board.ingest([elsewhere, current])
        #expect(
            board.checkmark(elsewhere) == .unopened,
            "coalesced send clears focus before a later completion in the same batch")
        board.open(current, at: 28, using: { _ in true })
        current.activity = .init(turn: "early", event: "completed", time: 29)
        elsewhere.lastPromptAt = 30
        board.ingest([elsewhere, current])
        #expect(
            board.checkmark(current) == .opened, "a reply before a history-only send stays gray regardless of row order"
        )
        current.activity = .init(turn: "late", event: "completed", time: 31)
        board.ingest([current])
        #expect(board.checkmark(current) == .unopened, "history-only send cleared focus")
        board.open(current, at: 32, using: { _ in true })
        func writeHook(_ id: String, _ activity: Activity) throws {
            try JSONEncoder().encode(activity).write(to: events.appendingPathComponent(id + ".json"), options: .atomic)
        }
        let stamp = Date().timeIntervalSince1970
        try writeHook(current.id, .init(turn: "live", event: "Stop", time: stamp - 3, promptAt: stamp - 4))
        board.events()
        let live = try #require(board.data.tasks[current.id])
        #expect(
            live.activity?.turn == "live" && board.checkmark(live) == .opened,
            "a live completion finishes gray in the current chat")
        let relaunched = Desk(support: root)
        relaunched.online = true
        #expect(!relaunched.isCurrent(live), "relaunch clears the highlight")
        #expect(relaunched.checkmark(live) == .opened, "automatic gray checkmarks persist")
        var later = live
        later.accept(.init(turn: "later", event: "Stop", time: stamp - 2))
        relaunched.ingest([later])
        #expect(relaunched.checkmark(later) == .unopened, "the current chat resets on relaunch")
        let unknown = UUID().uuidString
        try writeHook(unknown, .init(turn: "new", event: "PreModelRequest", time: stamp, promptAt: stamp - 2))
        try writeHook(current.id, .init(turn: "after", event: "Stop", time: stamp - 1))
        board.events()
        let after = try #require(board.data.tasks[current.id])
        #expect(
            after.activity?.turn == "after" && board.checkmark(after) == .unopened && board.data.tasks[unknown] == nil,
            "new chat clears focus before history discovery")
    }

    @Test func approvalAndRefreshTimers() throws {
        var waiting = other
        let time = Date().timeIntervalSince1970
        waiting.activity = Activity(turn: "pending", event: "PermissionRequest", time: time)
        board.data.ingest(waiting)
        board.tick()
        let pulse = try #require(board.pulse)
        #expect(
            abs(pulse.fireDate.timeIntervalSince1970 - time - Activity.approvalDelay) < 0.5,
            "wake when approval delay ends")
        board.planSync(Date().timeIntervalSince1970 - 200)
        #expect(board.timer == nil, "no idle polling")
        board.planSync(Date().timeIntervalSince1970)
        #expect(board.timer != nil, "resume after hook")
    }

    @Test func activitySummary() {
        board.now = 4000
        #expect(board.inactive(other), "old task")
        var fresh = other
        fresh.activity = Activity(turn: "b", event: "Stop", time: 3900)
        #expect(!board.inactive(fresh), "recent task")
        var run = fresh
        run.activity = Activity(turn: "c", event: "UserPromptSubmit", time: 3950)
        var alert = run
        alert.activity = Activity(turn: "board", event: "PermissionRequest", time: 3960)
        if board.phase(run) == .running {
            #expect(board.summary(TaskBlock(group: nil, items: [other, run])) == .running, "running first")
            #expect(board.summary(TaskBlock(group: nil, items: [run, alert, fresh])) == .attention, "approval first")
        }
    }

    @Test func automaticArchive() {
        board.now = 4000
        board.data.ingest(other)
        board.selected = "done"
        #expect(board.blocks().first?.archived == true, "auto archive")
        board.archive([other.id])
        #expect(board.blocks().count == 1 && board.blocks()[0].archived, "no duplicate")
        board.restore([other.id])
        #expect(board.blocks().isEmpty, "restored")
        board.selected = "all"
        #expect(board.blocks().first?.archived == false, "restored above Older")
    }

    @Test func groupArchivingAndFollowups() throws {
        board.now = 4000
        var active = Entry(id: UUID().uuidString, title: "Active", path: "/a", updated: 3850)
        active.accept(Activity(turn: "live", event: "UserPromptSubmit", time: 3850))
        board.data.ingest(active)
        board.data.ingest(other)
        let group = Folder(name: "Pair")
        board.data.groups = [group]
        board.move([active.id, other.id], group.id)
        board.query = other.title
        #expect(board.blocks().first?.archived == false, "search preserves a recent group's section")
        board.query = ""
        board.selection = [active.id]
        board.archive([active.id, "missing"])
        #expect(
            board.selection.isEmpty && board.data.done == [active.id: "live"],
            "archive only known rows and clear selection")
        #expect(board.data.membership[active.id] == group.id, "archive preserves group")
        #expect(
            board.blocks().count == 1 && board.blocks()[0].items.count == 2 && board.blocks()[0].archived,
            "manual and idle threads share Older")
        #expect(board.blocks(menu: true).first?.archived == true, "menu uses the same section")
        board.selected = "done"
        #expect(
            board.blocks().flatMap { $0.items.map(\.id) } == [active.id, other.id],
            "Archive matches Older in send order")
        board.restore([other.id])
        board.selected = "all"
        #expect(
            board.blocks().map(\.archived) == [false, true] && Set(board.blocks().map(\.id)).count == 2,
            "split a group across sections")
        board.archive([active.id, other.id])
        #expect(board.data.done.count == 2, "archive a selection")
        board.data = try JSONDecoder().decode(StateFile.self, from: JSONEncoder().encode(board.data))
        active.accept(Activity(turn: "live", event: "PreModelRequest", time: 3980, promptAt: 3850))
        board.data.ingest(active)
        #expect(board.data.done[active.id] != nil, "later activity with the old send time stays archived")
        active.accept(Activity(turn: "live", event: "UserPromptSubmit", time: 3990))
        board.data.ingest(active)
        #expect(
            board.data.done[active.id] == nil && board.blocks().first?.archived == false, "same-turn follow-up restores"
        )
        board.archive([active.id])
        active.accept(Activity(turn: "live", event: "Stop", time: 3999, promptAt: 3995))
        board.data.ingest(active)
        #expect(board.data.done[active.id] == nil, "follow-up preserved across coalesced hooks restores")
        board.data.membership = [:]
        var history = other
        history.lastPromptAt = 3998
        board.data.ingest(history)
        #expect(
            board.data.done.isEmpty && board.blocks().allSatisfy { !$0.archived },
            "history-only send restores even with stale status")
        board.archive([active.id, other.id])
        board.restore([active.id, other.id])
        #expect(board.data.done.isEmpty && board.blocks().allSatisfy { !$0.archived }, "restore a selection")
    }

    @Test func archiveSelectionAndDrag() {
        board.now = 5000
        let recent = Entry(id: UUID().uuidString, title: "Recent", path: "/a", updated: 1401, lastPromptAt: 1401)
        let expired = Entry(id: UUID().uuidString, title: "Expired", path: "/b", updated: 1400, lastPromptAt: 1400)
        let newer = Entry(id: UUID().uuidString, title: "Newer", path: "/c", updated: 4700, lastPromptAt: 4700)
        for item in [recent, expired, newer] { board.data.ingest(item) }
        let group = Folder(name: "Test")
        board.data.groups = [group]
        board.move([recent.id], group.id)
        board.selection = [recent.id, expired.id, newer.id]
        #expect(board.archivableSelection == [recent.id, newer.id], "archive shortcut skips automatically aged rows")
        board.archive(board.archivableSelection)
        #expect(board.archivableSelection.isEmpty && board.data.done.count == 2, "archive shortcut only applies once")
        #expect(board.blocks().allSatisfy { $0.archived }, "last recent thread can be archived")
        #expect(board.canDragBack(recent.id, at: 5000), "eligible just before timeout")
        #expect(!board.canDragBack(recent.id, at: 5001), "ineligible at timeout")
        #expect(!board.canDragBack(expired.id, at: 5000), "automatic archive cannot be dragged back")
        board.selection = [recent.id, newer.id, expired.id]
        board.dragBack(board.selection, at: 5000)
        #expect(board.data.done.isEmpty && board.selection == [expired.id], "multi-drag restores only eligible threads")
        #expect(
            board.data.membership[recent.id] == group.id && board.data.restoredAt == nil,
            "drag preserves group and original timer")
        #expect(
            board.blocks().map { $0.items[0].id } == [newer.id, recent.id, expired.id], "drag preserves send order")
        #expect(
            board.blocks(newestLast: true).map { $0.items[0].id } == [expired.id, recent.id, newer.id],
            "narrow board places Older above recent threads after a drag")
        board.now = 5001
        #expect(board.blocks().filter(\.archived).count == 2, "restored thread ages out on its original deadline")
        board.archive([recent.id])
        board.dragBack([recent.id, "missing", newer.id], at: 5001)
        #expect(
            board.data.done[recent.id] != nil && board.data.restoredAt == nil,
            "expired, unknown and already active rows are untouched")
        board.selection = [newer.id]
        board.selected = "done"
        #expect(board.archivableSelection.isEmpty, "no archive shortcut in Archive")
        board.selected = "settings"
        #expect(board.archivableSelection.isEmpty, "no archive shortcut in Settings")
        board.selected = "all"
        #expect(board.archivableSelection == [newer.id], "single-selection archive shortcut")
    }
}
