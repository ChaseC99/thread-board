import SwiftUI
import UserNotifications
import Observation

struct Folder:Codable,Identifiable,Hashable { var id=UUID().uuidString;var name:String }
struct ProjectShortcut: Identifiable, Hashable {
    static let limit = 6
    let name: String
    let path: String
    var id: String { path }
    var key: String { URL(filePath: path, directoryHint: .isDirectory).lastPathComponent }

    var newChatURL: URL? {
        let unreserved = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        guard let encoded = path.addingPercentEncoding(withAllowedCharacters: unreserved) else { return nil }
        return URL(string: "codex://new?path=\(encoded)")
    }
}

enum Checkmark: Int { case hidden, opened, unopened }
enum UsageSource: String, Codable {
    case codex = "Codex"
    case claude = "Claude"
}

struct StateFile:Codable,Equatable {
    var projectIcons: [String: ProjectIconStyle]?
    private var pinnedProjects: [String]?
    private var hiddenUsage: Set<UsageSource>?
    var restoredAt:[String:Double]?
    var openedTurns:[String:String]?
    var tasks=[String:Entry](),groups=[Folder](),membership=[String:String](),aliases=[String:String](),projects=[String:String](),hidden=Set<String>(),done=[String:String]()
    var expand=true,menu=true,dock=false,resurface=true,notify=false
    var darkMode: Bool? // Follow macOS until the user chooses an appearance.
    subscript(darkModeFor scheme: ColorScheme) -> Bool {
        get { darkMode ?? (scheme == .dark) }
        set { darkMode = newValue }
    }
    subscript(showsUsage source: UsageSource) -> Bool {
        get { hiddenUsage?.contains(source) != true }
        set {
            var hidden = hiddenUsage ?? []
            if newValue { hidden.remove(source) } else { hidden.insert(source) }
            hiddenUsage = hidden.isEmpty ? nil : hidden
        }
    }
    var projectPins: [String] { pinnedProjects ?? [] }
    func canPin(_ project: ProjectShortcut) -> Bool {
        project.path.hasPrefix("/") && !hidden.contains(project.key) && projectPins.count < ProjectShortcut.limit
    }
    mutating func togglePin(_ project: ProjectShortcut) {
        var pins = projectPins
        if let index = pins.firstIndex(of: project.key) {
            pins.remove(at: index)
        } else {
            guard canPin(project) else { return }
            pins.append(project.key)
        }
        pinnedProjects = pins.isEmpty ? nil : pins
    }
    var recentProjects: [ProjectShortcut] {
        projectShortcuts(recentOnly: true)
    }
    var settingsProjects: [ProjectShortcut] {
        projectShortcuts(recentOnly: false).sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
    }
    private func projectShortcuts(recentOnly: Bool) -> [ProjectShortcut] {
        let newestFirst = tasks.values.sorted {
            $0.recency == $1.recency ? $0.id < $1.id : $0.recency > $1.recency
        }
        var seen = Set<String>()
        let pins = recentOnly ? projectPins : []
        var pinned = [String: ProjectShortcut]()
        var shortcuts = [ProjectShortcut]()
        for entry in newestFirst where !entry.isClaude {
            // Project settings use the folder name. Open its most recently used checkout.
            guard let key = entry.project else { continue }
            if recentOnly && (!entry.path.hasPrefix("/") || hidden.contains(key)) { continue }
            guard seen.insert(key).inserted else { continue }
            let shortcut = ProjectShortcut(name: projects[key] ?? key, path: entry.path)
            if pins.contains(key) {
                pinned[key] = shortcut
            } else if !recentOnly || shortcuts.count < ProjectShortcut.limit {
                shortcuts.append(shortcut)
            }
            if recentOnly && pinned.count == pins.count && pinned.count + shortcuts.count >= ProjectShortcut.limit {
                break
            }
        }
        guard recentOnly else { return shortcuts }
        let visiblePins = pins.compactMap { pinned[$0] }.prefix(ProjectShortcut.limit)
        let recent = shortcuts.prefix(ProjectShortcut.limit - visiblePins.count).sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.key < $1.key : order == .orderedAscending
        }
        return Array(visiblePins) + recent
    }
    mutating func renameProject(_ project: ProjectShortcut, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        projects[project.key] = trimmed.isEmpty || trimmed == project.key ? nil : trimmed
    }
    subscript(iconFor project: ProjectShortcut) -> ProjectIconStyle {
        get { projectIcons?[project.key] ?? ProjectIconStyle() }
        set {
            if projectIcons == nil { projectIcons = [:] }
            projectIcons?[project.key] = newValue == ProjectIconStyle() ? nil : newValue
        }
    }
    func isProjectHidden(_ entry:Entry)->Bool {!hidden.isEmpty && entry.project.map(hidden.contains) == true}
    mutating func move(_ ids: Set<String>, to group: String?) {
        for id in ids where tasks[id] != nil { membership[id] = group }
    }
    mutating func removeGroup(_ id: String) {
        membership = membership.filter { $0.value != id }
        groups.removeAll { $0.id == id }
    }
    mutating func markOpened(_ id:String, turn:String) {
        if openedTurns == nil {openedTurns=[:]}
        openedTurns?[id]=turn
    }
    mutating func ingest(_ entry:Entry) {
        var e=entry
        // A history refresh may predate a live submission, or lack a timestamp.
        let previous=tasks[e.id]
        e.notePrompt(previous?.lastPromptAt)
        if let last=done[e.id] {
            // A follow-up can be submitted while the same turn is still running.
            let baseline=previous?.lastPromptAt ?? previous?.activity?.time ?? previous?.updated ?? 0
            let sent=(e.lastPromptAt ?? 0) > baseline
            let newTurn=e.activity.map{$0.turn != last && (!last.isEmpty || e.updated > (previous?.updated ?? 0))} ?? false
            // Claude assigns a completion ID only when the reply finishes.
            // Finishing the reply we just archived isn't another turn.
            if sent || (resurface && newTurn && (!e.isClaude || previous?.activity != nil)) {done[e.id]=nil}
        }
        tasks[e.id]=e
    }
}
struct TaskBlock:Identifiable {
    var group:Folder?; var items:[Entry] = []
    var archived=false
    var id:String {(archived ? "aged-":"")+(group?.id ?? items[0].id)}
}

struct BoardSearch: Equatable {
    var text = ""
    var project: String?
    var isEmpty: Bool { project == nil && text.isEmpty }
    var term: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
}

let home=FileManager.default.homeDirectoryForCurrentUser
@MainActor @Observable
final class Desk {
    private let requests=DispatchQueue(label:"local.agentdesk.reads",qos:.utility)
    var boardVisible = false
    var menuVisible = false
    var codexRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: "com.openai.codex").isEmpty
    // Share the existing app-server connection. A refresh can replace it
    // while a card is waiting, so discard results from a retired feed.
    func withFeed<T>(_ read: @escaping (Feed) throws -> T) async -> T? {
        guard !Task.isCancelled else { return nil }
        let reader = feed
        let value: T? = await withCheckedContinuation { completion in
            requests.async(execute: DispatchWorkItem {
                completion.resume(returning: try? read(reader))
            })
        }
        return reader === feed && !Task.isCancelled ? value : nil
    }
    var usage: UsageWindow?
    var usageBusy = false
    var usageAllowed: Bool?
    private(set) var claudeUsage: ClaudeUsage?
    private(set) var claudeUsageBusy = false
    private var lastClaudeUsage = Date.distantPast

    func checkClaudeUsage(_ force: Bool = false) {
        guard data[showsUsage: .claude], boardVisible, !claudeUsageBusy,
              force || -lastClaudeUsage.timeIntervalSinceNow >= 2 else { return }
        claudeUsageBusy = true
        let support = file.deletingLastPathComponent()
        Task {
            claudeUsage = await Task.detached(priority: .utility) {
                ClaudeUsage.read(calibrationDirectory: support)
            }.value
            lastClaudeUsage = .now
            claudeUsageBusy = false
        }
    }

    private var lastUsage = Date.distantPast
    func checkUsage(_ force: Bool = false) {
        guard online, boardVisible, !usageBusy, force || -lastUsage.timeIntervalSinceNow >= 60 else { return }
        usageBusy = true
        Task {
            let result = await withFeed { try $0.readUsage() }
            lastUsage = .now
            usage = result?.0
            usageAllowed = result?.1
            usageBusy = false
        }
    }
    var data = StateFile() { didSet { if oldValue != data { save() } } }
    var now=Date().timeIntervalSince1970
    var last:Date?
    var trusted = -1
    var error=""
    var online = false
    private var listID = "all"
    var selected: String {
        get { listID }
        set {
            guard listID != newValue else { return }
            listID = newValue
            search = BoardSearch()
        }
    }
    // Changing scope refines the current query. Sidebar navigation starts a new one.
    func selectSearchScope(_ id: String) {
        listID = id
    }
    var selection=Set<String>()
    var search = BoardSearch()
    private var currentChat: (id: String, since: Double, autoOpened: Activity?)?
    func isCurrent(_ entry:Entry)->Bool {currentChat?.id == entry.id}
    var settingsChanged:(()->Void)?
    var openWindow:(()->Void)?
    let file:URL
    private let eventDirectory:URL
    var feed = Feed()
    @ObservationIgnored private var claudeMonitor: ClaudeMonitor?
    private var claudeIDs = Set<String>()
    private var claudePhases = [String: Phase]()
    private var busy = false
    private var queuedLimit: Int?
    private(set) var pulse: Timer?
    var sessionFiles = [String: URL]()
    var pendingRequests = [String: PendingRequests]() {
        didSet { if pendingRequests != oldValue { tick() } }
    }
    private var watcher:DispatchSourceFileSystemObject?
    private var debounce:DispatchWorkItem?
    var checking=false
    var result=""
    private(set) var manualRevision = 0
    func manualRefresh() {
        checking = true
        result = "Refreshing…"
        claudeMonitor?.refresh()
        checkClaudeUsage(true)
        refresh(true)
    }
    private func finish(_ message: String) {
        checking = false
        result = message
        manualRevision += 1
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [manualRevision] in
            if !self.checking && self.manualRevision == manualRevision { self.result = "" }
        }
    }
    private func watch(){
        try? FileManager.default.createDirectory(at:eventDirectory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let fd=Darwin.open(eventDirectory.path,O_EVTONLY | O_CLOEXEC)
        guard fd>=0 else{return}
        let source=DispatchSource.makeFileSystemObjectSource(fileDescriptor:fd,eventMask:[.write,.rename,.delete],queue:.main)
        source.setCancelHandler{Darwin.close(fd)}
        source.setEventHandler{[weak self] in
            guard let self else{return}
            let flags=self.watcher?.data ?? []
            if flags.contains(.rename) || flags.contains(.delete){self.watcher?.cancel();self.watcher=nil;self.watch()}
            self.debounce?.cancel()
            let task=DispatchWorkItem{[weak self] in self?.events()}
            self.debounce=task
            DispatchQueue.main.asyncAfter(deadline:.now()+0.12,execute:task)
        }
        watcher=source;source.resume()
    }
    func tick() {
        let previous = now
        now = Date().timeIntervalSince1970
        checkApprovals(since: previous)
        scheduleDeadline()
    }

    private func scheduleDeadline() {
        // A quiet board needs no heartbeat. Wake for the next real transition.
        pulse?.invalidate()
        pulse = nil
        var deadline = Double.infinity
        for entry in data.tasks.values {
            let archive = ageStamp(entry) + Self.archiveInterval
            if archive > now { deadline = min(deadline, archive) }
            guard let activity = entry.activity else { continue }
            switch entry.status(true, now) {
            case .attention: deadline = min(deadline, activity.time + 300)
            case .running:
                deadline = min(deadline, activity.approvalAt ?? activity.time + 900)
                if let pending = pendingRequests[entry.id], pending.turn == activity.turn,
                   let ready = pending.reviewAt, ready > now {
                    deadline = min(deadline, ready)
                }
            case .finished: if entry.showCheck(at: now) { deadline = min(deadline, activity.time + 3600) }
            default: break
            }
        }
        if deadline.isFinite {
            pulse = Timer.scheduledTimer(withTimeInterval: max(0.05, deadline - Date.now.timeIntervalSince1970 + 0.05), repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
        }
    }

    // Only one surface watches requests. The menu includes every
    // visible project, even if the board has a narrower selection or search.
    func activeTurns(in blocks: [TaskBlock], menu: Bool = false) -> [String: WatchedTurn] {
        guard online, codexRunning, menu == menuVisible, menu || boardVisible else { return [:] }
        var turns = [String: WatchedTurn]()
        for block in blocks where !block.archived {
            for entry in block.items where entry.status(true, now).isActive {
                if let turn = entry.activity?.turn, let file = sessionFiles[entry.id] {
                    turns[entry.id] = WatchedTurn(turn: turn, file: file)
                }
            }
        }
        return turns
    }

    func watchRequests(_ turns: [String: WatchedTurn]) async {
        guard !turns.isEmpty else { return }
        for await pending in WatchedTurn.updates(for: turns) {
            guard !Task.isCancelled else { return }
            pendingRequests = pending
        }
    }
    private func checkApprovals(since previous:Double) {
        for var entry in data.tasks.values {
            guard let request=entry.activity, let ready=request.approvalAt,
                  previous < ready, ready <= now else {continue}
            // The hook file can change just before the watcher processes it.
            if let event=readEvent(entry.id) {entry.accept(event)}
            if entry != data.tasks[entry.id] {ingest([entry])}
            if entry.activity != request {continue}
            guard data.notify, now-ready < 5, !data.isProjectHidden(entry),
                  data.done[entry.id]==nil, phase(entry) == .attention else {continue}
            let content=UNMutableNotificationContent()
            content.title="Review request in Codex"
            content.body=title(entry)
            UNUserNotificationCenter.current().add(.init(identifier:entry.id,content:content,trigger:nil))
        }
    }
    func checkmark(_ entry:Entry)->Checkmark {
        guard phase(entry) == .finished, data.done[entry.id]==nil, entry.showCheck(at:now),
              let turn=entry.activity?.turn else {return .hidden}
        return data.openedTurns?[entry.id]==turn ? .opened : .unopened
    }
    func checkmark(_ block:TaskBlock)->Checkmark {
        block.items.lazy.map(checkmark).max(by:{$0.rawValue < $1.rawValue}) ?? .hidden
    }
    private var marks = [String: (stamp: Double, event: Activity?)]()
    private var valid=true
    init(support:URL=home.appendingPathComponent("Library/Application Support/Agent Desk")){
        file=support.appendingPathComponent("tasks.json")
        eventDirectory=support.appendingPathComponent("Events")
        try? FileManager.default.createDirectory(at:support,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        if FileManager.default.fileExists(atPath:file.path) {
            do { data=try JSONDecoder().decode(StateFile.self,from:Data(contentsOf:file)) }
            catch {valid=false;self.error="Cannot read tasks.json. Saving paused to preserve it."}
        }
    }
    private func save(){
        guard valid else{return}
        do {try JSONEncoder().encode(data).write(to:file,options:.atomic)}
        catch {self.error="Could not save your task list."}
    }
    func start() {
        watch()
        events()
        claudeMonitor = ClaudeMonitor { [weak self] in self?.ingestClaude($0) }
        claudeMonitor?.start()
        refresh(true)
    }

    func ingestClaude(_ snapshot: ClaudeSnapshot, at time: Double = Date.now.timeIntervalSince1970) {
        // Keep live state out of tasks.json. After a crash or relaunch, only a
        // currently running Desktop process can supply a spinner or a hand.
        var phases = [String: Phase]()
        var rows = [Entry]()
        for chat in snapshot.chats where chat.isArchived != true {
            let process = snapshot.process(for: chat)
            guard let row = chat.entry(previous: data.tasks[chat.sessionId], process: process) else { continue }
            phases[chat.sessionId] = process?.phase
            rows.append(row)
        }
        rows.sort { $0.recency == $1.recency ? $0.id < $1.id : $0.recency > $1.recency }
        let ids = Set(rows.map(\.id))
        let changed = claudeIDs != ids || claudePhases != phases
        claudeIDs = ids
        claudePhases = phases
        // Refresh already grouped/renamed rows even after they leave the recent 30.
        var updates = rows.enumerated().compactMap { index, row -> Entry? in
            let existing = data.tasks[row.id]
            guard index < 30 || existing != nil || phases[row.id] != nil else { return nil }
            return row == existing ? nil : row
        }
        // Titles and messages arrive independently. A title alone cannot add
        // a chat, advance its clock or undo an archive.
        for id in Set(snapshot.promptTimes.keys).union(snapshot.titles.keys) {
            let previous = data.tasks[id]
            let sent = max(snapshot.promptTimes[id] ?? 0, previous?.lastPromptAt ?? 0)
            guard sent > 0, sent <= time, time - sent < Self.archiveInterval else { continue }
            let name = snapshot.titles[id] ?? previous?.title ?? "Chat · " + id.suffix(6)
            let row = Entry(id: id, title: name, path: "", updated: sent, lastPromptAt: sent)
            if row != previous { updates.append(row) }
        }
        if !updates.isEmpty { ingest(updates) }
        if !updates.isEmpty || changed { tick() }
    }

    // Combine sends, completions and discovery into one targeted history read.
    // A new chat can take a few seconds to appear in the state database.
    private var pending = [String:Int]()
    private var discovery: DispatchWorkItem?
    private let delays = [0.5, 1, 3, 8, 20]
    var pendingLookups: [String:Int] {
        if boardVisible || menuVisible { return pending }
        // An opt-in approval alert needs the new chat's title and project.
        // Allow one event-driven lookup, never a background retry.
        guard data.notify else { return [:] }
        return pending.filter { id, attempt in
            attempt == 0 && data.tasks[id] == nil && marks[id]?.event?.approvalAt != nil
        }
    }
    private func discover() {
        guard !busy, let attempt = pendingLookups.values.min() else { return }
        discovery?.cancel()
        let job = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let ids = Array(self.pendingLookups.keys.prefix(100))
            if !ids.isEmpty { self.refresh(ids: ids) }
        }
        discovery = job
        DispatchQueue.main.asyncAfter(deadline: .now() + delays[attempt], execute: job)
    }
    // Hook files and history rows can arrive in any order. Compare send and
    // completion times across the whole batch before marking a reply opened.
    @discardableResult
    func ingest(_ entries:[Entry], promptTimes:[String:Double]=[:])->Int {
        var next=data
        var leftAt:Double?
        func noteSend(_ id:String,_ time:Double?) {
            // Replaying a known prompt during a history refresh isn't a new send.
            guard let chat = currentChat, id != chat.id, let time,
                  time > chat.since, time > (data.tasks[id]?.lastPromptAt ?? 0) else { return }
            leftAt=min(leftAt ?? time,time)
        }
        for (id,time) in promptTimes where data.tasks[id] != nil {
            noteSend(id,time)
            next.tasks[id]?.notePrompt(time)
        }
        var changes=0
        for entry in entries {
            noteSend(entry.id,entry.lastPromptAt)
            next.ingest(entry)
            if data.tasks[entry.id] != next.tasks[entry.id] {changes+=1}
        }
        if let chat = currentChat {
            // Discovery can confirm a send that preceded an automatically opened reply.
            if let leftAt, let reply = chat.autoOpened, reply.time >= leftAt,
               next.openedTurns?[chat.id] == reply.turn {
                next.openedTurns?[chat.id] = nil
            }
            if let entry = next.tasks[chat.id], next.done[chat.id] == nil,
               let reply = entry.activity, entry.status(true, now) == .finished,
               reply.time < (leftAt ?? .infinity), next.openedTurns?[chat.id] != reply.turn {
                next.markOpened(chat.id, turn: reply.turn)
                currentChat?.autoOpened = reply
            }
            if leftAt != nil { currentChat = nil }
        }
        if next != data {data=next}
        return changes
    }
    func refreshIfNeeded() {
        tick()
        if !online || (last ?? .distantPast).timeIntervalSinceNow < -60 {
            claudeMonitor?.refresh()
            refresh()
        } else { discover() }
    }

    func refresh(_ force: Bool = false, ids: [String] = [], limit: Int = 30) {
        guard !busy else {
            if force { queuedLimit = max(queuedLimit ?? 0, limit) }
            return
        }
        busy = true
        discovery?.cancel()
        // Leave any hook arriving during this read queued for the next one.
        let batch = ids.isEmpty ? pending : pending.filter { ids.contains($0.key) }
        for id in batch.keys { pending[id] = nil }
        if !feed.process.isRunning {
            if feed.process.executableURL != nil { feed = Feed() }
            feed.process.terminationHandler = { [weak self] process in
                DispatchQueue.main.async {
                    if self?.feed.process === process { self?.online = false }
                }
            }
        }
        let saved = data.tasks
        let legacy = last == nil && ids.isEmpty
            ? Set(saved.values.filter { !$0.isClaude && $0.lastPromptAt == nil }.map(\.id)) : []
        Task {
            let snapshot = await withFeed { feed in
                let list = try feed.load(limit, ids: ids, saved: saved)
                let backfill = feed.promptTimes(for: legacy.subtracting(list.map(\.id)))
                return (list, backfill, force ? feed.trustedHooks() : nil, feed.sessionFiles)
            }
            busy = false
            defer {
                for (id, attempt) in batch where data.tasks[id] == nil && pending[id] == nil {
                    let next = ids.isEmpty ? attempt : attempt + 1
                    if next < delays.count { pending[id] = next }
                }
                if let limit = queuedLimit {
                    queuedLimit = nil
                    refresh(true, limit: limit)
                } else { discover() }
            }
            guard let (list, backfill, count, files) = snapshot else {
                online = false
                feed.close()
                feed = Feed()
                if checking && queuedLimit == nil { finish("Codex refresh failed") }
                return
            }
            if let count { trusted = count }
            sessionFiles = files
            online = feed.process.isRunning
            last = .now
            let changes = ingestHistory(list, backfill: backfill)
            if force && checking && queuedLimit == nil {
                if data[showsUsage: .codex] { checkUsage(true) }
                finish(changes == 0 ? "Up to date · \(list.count) Codex chats checked" : "Updated \(changes) of \(list.count) Codex chats")
            }
            tick()
        }
    }

    @discardableResult
    func ingestHistory(_ rows: [Entry], backfill: [String: Double] = [:]) -> Int {
        ingest(rows.map(reconcile), promptTimes: backfill)
    }

    private func reconcile(_ row: Entry) -> Entry {
        var entry = row
        if let old = data.tasks[row.id]?.activity {
            if entry.activity == nil, old.time >= entry.updated, Hooks.names.contains(old.event) { entry.activity = old }
            if let fresh = entry.activity, old.turn != fresh.turn,
               old.time > fresh.time, old.time > entry.updated + 1 { entry.activity = old }
        }
        if let mark = marks[row.id], let event = mark.event ?? readEvent(row.id) {
            if mark.event == nil { marks[row.id]?.event = event }
            entry.accept(event)
        }
        return entry
    }
    private func readEvent(_ id:String)->Activity? {
        let url=eventDirectory.appendingPathComponent(id+".json")
        guard let d=try? Data(contentsOf:url) else {return nil}
        return try? JSONDecoder().decode(Activity.self,from:d)
    }
    func events(){
        let time=Date().timeIntervalSince1970
        var updates = [Entry]()
        let queued = pendingLookups.count
        guard let files=try? FileManager.default.contentsOfDirectory(at:eventDirectory,includingPropertiesForKeys:[.contentModificationDateKey]) else{return}
        for url in files where url.pathExtension=="json" {
            let id=url.deletingPathExtension().lastPathComponent
            guard UUID(uuidString:id) != nil,let stamp=try? url.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970,marks[id]?.stamp != stamp else {continue}
            let event = (data.tasks[id] != nil || time - stamp < 180) ? readEvent(id) : nil
            marks[id] = (stamp, event)
            guard var e=data.tasks[id] else {
                // Temporary sessions also submit prompts. Only count a send once
                // history returns the chat and reconcile applies its cached hook.
                if time - stamp < 180 && pending[id] == nil { pending[id] = 0 }
                continue
            }
            guard let event else { continue }
            let previous = e
            e.accept(event)
            guard e != previous else { continue }
            updates.append(e)
            if e.lastPromptAt != previous.lastPromptAt || e.activity?.turn != previous.activity?.turn
                || event.event == "Stop" || event.event == "Interrupt" {
                pending[id] = 0
            }
        }
        if pendingLookups.count > queued { discover() }
        if !updates.isEmpty, ingest(updates) > 0 { tick() }
    }
    func phase(_ e:Entry)->Phase {
        if e.isClaudeChat { return .untracked }
        if e.isClaudeCode { return claudePhases[e.id] ?? e.status(true, now) }
        let p=e.status(online,now,pending:pendingRequests[e.id])
        if p.isActive && !codexRunning {return .unknown}
        return p
    }
    func title(_ e:Entry)->String {data.aliases[e.id] ?? e.title}
    func project(_ e:Entry)->String? {e.project.map{data.projects[$0] ?? $0}}
    private static let archiveInterval:TimeInterval=3600
    func ageStamp(_ e:Entry)->Double {
        // Older versions saved the visit in updated. Keep those rows in
        // Older until a real send or an explicit restore.
        if e.isClaudeChat { return max(e.lastPromptAt ?? -.infinity, data.restoredAt?[e.id] ?? -.infinity) }
        return max(e.lastPromptAt ?? 0,e.activity?.time ?? e.updated,data.restoredAt?[e.id] ?? 0)
    }
    var archivableSelection:Set<String> {
        guard !selection.isEmpty,selected != "done",selected != "settings" else {return []}
        return selection.intersection(blocks().filter{!$0.archived}.flatMap{$0.items.map(\.id)})
    }
    // One entry per user action. Keep only the fields archiving changes, since chats keep updating.
    private var archiveHistory = [[(id: String, restoredAt: Double?)]]()

    func archive(_ ids: Set<String>) {
        var next = data
        var changes = [(id: String, restoredAt: Double?)]()
        for id in ids {
            guard let entry = next.tasks[id], next.done[id] == nil else { continue }
            changes.append((id, next.restoredAt?[id]))
            next.done[id] = entry.activity?.turn ?? ""
            next.restoredAt?[id] = nil
        }
        if !changes.isEmpty {
            archiveHistory.append(changes)
            data = next
        }
        selection.subtract(ids)
    }

    // A manual restore or a new message may already have undone part or all of a batch.
    private var lastArchiveIndex: Int? {
        archiveHistory.lastIndex { batch in
            batch.contains { data.done[$0.id] != nil && data.tasks[$0.id] != nil }
        }
    }

    var canUndoArchive: Bool { lastArchiveIndex != nil }

    func undoArchive() {
        guard let index = lastArchiveIndex else { return }
        let changes = archiveHistory[index]
        archiveHistory.removeSubrange(index...)
        var next = data
        for (id, restoredAt) in changes where next.done[id] != nil && next.tasks[id] != nil {
            next.done[id] = nil
            next.restoredAt?[id] = restoredAt
            selection.remove(id)
        }
        data = next
        scheduleDeadline()
    }

    func restore(_ ids: Set<String>, resetAt time: Double? = Date.now.timeIntervalSince1970) {
        guard !ids.isEmpty else { return }
        var next = data
        if time != nil && next.restoredAt == nil { next.restoredAt = [:] }
        for id in ids where next.tasks[id] != nil {
            next.done[id] = nil
            if let time { next.restoredAt?[id] = time }
        }
        data = next
        selection.subtract(ids)
        if time != nil { scheduleDeadline() }
    }
    func canDragBack(_ id:String,at time:Double)->Bool {
        guard data.done[id] != nil,let entry=data.tasks[id] else {return false}
        return time-ageStamp(entry)<Self.archiveInterval
    }
    func dragBack(_ ids:Set<String>,at time:Double=Date().timeIntervalSince1970){
        // Undo only the manual archive. Explicit Restore grants a fresh hour.
        restore(ids.filter { canDragBack($0, at: time) }, resetAt: nil)
    }
    func summary(_ b:TaskBlock)->Phase {
        b.items.lazy.map(phase).min(by:{$0.rawValue<$1.rawValue}) ?? .unknown
    }

    func projectSuggestions(in blocks: [TaskBlock]) -> [ProjectShortcut] {
        let term = search.term
        guard search.project == nil, !term.isEmpty else { return [] }

        // Reuse the matching rows so suggestions follow the current list, including Archive.
        var seen = Set<String>()
        var matches: [(project: ProjectShortcut, prefix: Bool)] = []
        for entry in blocks.lazy.flatMap(\.items) {
            guard let key = entry.project, seen.insert(key).inserted else { continue }
            let name = data.projects[key] ?? key
            let names = [name, key]
            guard names.contains(where: { $0.localizedCaseInsensitiveContains(term) }) else { continue }
            let prefix = names.contains {
                $0.range(of: term, options: [.anchored, .caseInsensitive], locale: .current) != nil
            }
            matches.append((ProjectShortcut(name: name, path: entry.path), prefix))
        }
        return matches.sorted {
            if $0.prefix != $1.prefix { return $0.prefix }
            let order = $0.project.name.localizedStandardCompare($1.project.name)
            return order == .orderedSame ? $0.project.key < $1.project.key : order == .orderedAscending
        }.map(\.project)
    }

    func blocks(menu:Bool=false,newestLast:Bool=false)->[TaskBlock] {
        let key=menu ? "all":selected
        let filter = menu ? BoardSearch() : search
        let q = filter.term
        let rows=data.tasks.values.filter{e in
            if e.isClaudeCode && !claudeIDs.contains(e.id) { return false }
            let g=data.membership[e.id]
            return !data.isProjectHidden(e) && (key=="all" || key=="done" || key==g || (key=="loose" && g==nil))
        }
        func before(_ a:Entry,_ b:Entry)->Bool {
            let x=a.lastPromptAt ?? 0, y=b.lastPromptAt ?? 0
            return x==y ? a.id<b.id : x>y
        }
        let map=Dictionary(grouping:rows){data.membership[$0.id] ?? $0.id}
        var result=[TaskBlock]()
        for (id,items) in map {
            let group=data.groups.first{$0.id==id}
            // Classify the whole group before search filters out any active members.
            let aged = items.allSatisfy {
                data.done[$0.id] != nil || (claudePhases[$0.id] == nil && now - ageStamp($0) >= Self.archiveInterval)
            }
            let matches = items.filter { e in
                if let project = filter.project, e.project != project { return false }
                return q.isEmpty || [title(e), e.title, project(e) ?? "", group?.name ?? "", e.path, e.app.rawValue]
                    .contains { $0.localizedCaseInsensitiveContains(q) }
            }
            let sections = Dictionary(grouping: matches) { entry in
                aged || data.done[entry.id] != nil ||
                    (entry.isClaudeChat && entry.lastPromptAt == nil && data.restoredAt?[entry.id] == nil)
            }
            for (archived,entries) in sections where archived || key != "done" {
                result.append(TaskBlock(group:menu && entries.count==1 ? nil:group,
                                        items:entries.sorted(by:before),archived:archived))
            }
        }
        result.sort{a,b in
            if a.archived != b.archived {return !a.archived}
            return before(a.items[0],b.items[0])
        }
        // Rank each group by its latest send before reversing its visible rows.
        if newestLast {
            result.reverse()
            for index in result.indices {result[index].items.reverse()}
        }
        return result
    }
    func newChat(in project: ProjectShortcut, using launch: (URL) -> Bool = NSWorkspace.shared.open) {
        // Let Codex resolve the path. Thread Board doesn't need to access the checkout.
        guard let url = project.newChatURL, launch(url) else { error = "Unable to open Codex."; return }
    }
    func open(_ e:Entry, at time:Double=Date().timeIntervalSince1970, using launch:(URL)->Bool = NSWorkspace.shared.open){
        guard launch(e.url) else {error="Unable to open \(e.app.rawValue).";openWindow?();return}
        currentChat = (e.id, time, nil)
        guard checkmark(e) == .unopened, let turn=e.activity?.turn,
              data.tasks[e.id]?.activity?.turn==turn else {return}
        data.markOpened(e.id,turn:turn)
    }
    func copy(_ e:Entry){NSPasteboard.general.clearContents();NSPasteboard.general.setString(e.url.absoluteString,forType:.string)}
    func edit(_ caption:String,_ value:String,allowEmpty:Bool=false)->String?{
        openWindow?()
        let a=NSAlert();a.messageText=caption;a.addButton(withTitle:"Save");a.addButton(withTitle:"Cancel")
        let field=NSTextField(string:value);field.frame=NSRect(x:0,y:0,width:300,height:24);a.accessoryView=field;a.window.initialFirstResponder=field
        guard a.runModal() == .alertFirstButtonReturn else{return nil}
        let s=field.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
        return s.isEmpty && !allowEmpty ? nil:s
    }
    func group(_ ids:Set<String>){
        guard let name=edit("New Group","New Group") else{return}
        let group = Folder(name: name)
        var next = data
        next.groups.append(group)
        next.move(ids, to: group.id)
        data = next
        selected = group.id
    }
    func alias(_ e:Entry){
        if let s=edit("Local task name",title(e),allowEmpty:true){data.aliases[e.id]=s.isEmpty || s==e.title ? nil:s}
    }
}
