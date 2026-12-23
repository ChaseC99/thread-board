import SwiftUI
import UserNotifications
import ServiceManagement

struct Folder:Codable,Identifiable,Hashable { var id=UUID().uuidString;var name:String }
enum Checkmark: Int { case hidden, opened, unopened }
struct StateFile:Codable,Equatable {
    var restoredAt:[String:Double]?
    var openedTurns:[String:String]?
    var tasks=[String:Entry](),groups=[Folder](),membership=[String:String](),aliases=[String:String](),projects=[String:String](),hidden=Set<String>(),done=[String:String]()
    var expand=true,menu=true,dock=false,resurface=true,notify=false
    var projectNames:[String] {Set(tasks.values.compactMap(\.project)).sorted()}
    func isProjectHidden(_ entry:Entry)->Bool {entry.project.map(hidden.contains) ?? false}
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
            if sent || (resurface && newTurn) {done[e.id]=nil}
        }
        tasks[e.id]=e
    }
}
struct TaskBlock:Identifiable {
    var group:Folder?; var items:[Entry] = []
    var archived=false
    var id:String {(archived ? "aged-":"")+(group?.id ?? items[0].id)}
}
let home=FileManager.default.homeDirectoryForCurrentUser
final class Desk:ObservableObject {
    private let requests=DispatchQueue(label:"local.agentdesk.reads",qos:.utility)
    @Published var boardVisible = false
    // Share the existing app-server connection. A refresh can replace it
    // while a card is waiting, so discard results from a retired feed.
    @MainActor func readActivity<T>(_ read: @escaping (Feed) throws -> T) async -> T? {
        let reader = feed
        let value: T? = await withCheckedContinuation { completion in
            requests.async(execute: DispatchWorkItem {
                completion.resume(returning: reader.process.isRunning ? try? read(reader) : nil)
            })
        }
        return reader === feed && !Task.isCancelled ? value : nil
    }
    @Published var usage=[UsageWindow]()
    @Published var usageBusy=false
    @Published var usageAllowed:Bool?
    var lastUsage:Date?
    func checkUsage(_ force:Bool=false){
        if !force,let lastUsage,Date().timeIntervalSince(lastUsage)<60 {return}
        guard !usageBusy else{return}
        usageBusy=true
        let reader=feed
        requests.async {
            let result=try? reader.readUsage()
            DispatchQueue.main.async {
                self.lastUsage=Date()
                self.usage=result?.0 ?? []
                self.usageAllowed=result?.1
                self.usageBusy=false
            }
        }
    }
    @Published var data=StateFile() {didSet{if oldValue != data {save()}}}
    @Published var now=Date().timeIntervalSince1970
    @Published var last:Date?
    @Published var trusted = -1
    @Published var error=""
    @Published var online=false
    @Published var selected="all"
    @Published var selection=Set<String>()
    @Published var query=""
    @Published private var currentChat:(id:String, since:Double)?
    func isCurrent(_ entry:Entry)->Bool {currentChat?.id == entry.id}
    var settingsChanged:(()->Void)?
    var openWindow:(()->Void)?
    let file:URL
    private let eventDirectory:URL
    var feed=Feed(),busy=false,limit=30
    var timer:Timer?,pulse:Timer?
    private var questionTimer:Timer?
    private var readingQuestions=false
    @Published private(set) var pendingQuestions=[String:String]()
    var watcher:DispatchSourceFileSystemObject?
    var debounce:DispatchWorkItem?
    var reconcile:DispatchWorkItem?
    @Published var checking=false
    @Published var result=""
    var feedback=0
    func manualRefresh(){
        checkUsage(true)
        feedback+=1;checking=true;result="Refreshing…"
        refresh(true)
    }
    func finish(_ message:String){
        let token=feedback
        DispatchQueue.main.asyncAfter(deadline:.now()+0.45){
            guard self.feedback==token else{return}
            self.checking=false;self.result=message
            DispatchQueue.main.asyncAfter(deadline:.now()+4){
                if self.feedback==token {self.result=""}
            }
        }
    }
    func watch(){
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
    func afterEvent(){
        reconcile?.cancel()
        let task=DispatchWorkItem{[weak self] in
            guard let self else{return}
            if self.busy {self.afterEvent()} else {self.refresh()}
        }
        reconcile=task;DispatchQueue.main.asyncAfter(deadline:.now()+1.2,execute:task)
    }
    func tick(){
        let time=Date().timeIntervalSince1970
        let previous=now
        now=time
        if last != nil && !feed.process.isRunning {online=false}
        pulse?.invalidate()
        checkApprovals(since:previous)
        let phaseDelay=data.tasks.values.compactMap{e->Double? in
            guard let a=e.activity else{return nil}
            let seconds:Double
            switch e.status(true,time){
            case .attention:seconds=300
            case .running:
                if let ready=a.approvalAt {return ready-time}
                seconds=900
            case .finished:guard e.showCheck(at:time) else{return nil};seconds=3600
            default:return nil
            }
            return max(0.1,a.time+seconds-time)
        }.min() ?? 150
        let ageDelay=data.tasks.values.map{ageStamp($0)+Self.archiveInterval-time}.filter{$0>0}.min() ?? 150
        let delay=min(ageDelay,phaseDelay)
        pulse=Timer.scheduledTimer(withTimeInterval:min(150,delay+0.05),repeats:false){[weak self] _ in self?.tick()}
        checkQuestions()
    }
    // Question cards have no PermissionRequest hook. Check only active turns,
    // using the same serial connection as history and usage.
    private func checkQuestions() {
        guard !readingQuestions, questionTimer==nil else {return}
        var turns=[String:String]()
        if online && feed.process.isRunning {
            for entry in data.tasks.values where data.done[entry.id]==nil && !data.isProjectHidden(entry) {
                if entry.status(true,now).isActive {turns[entry.id]=entry.activity?.turn}
            }
        }
        guard !turns.isEmpty else {
            if !pendingQuestions.isEmpty {pendingQuestions=[:]}
            return
        }
        readingQuestions=true
        let reader=feed, active=turns
        requests.async { [weak self] in
            let pending=reader.pendingQuestions(active)
            DispatchQueue.main.async { [weak self] in
                guard let self else {return}
                self.readingQuestions=false
                guard self.feed === reader, self.online else {self.checkQuestions();return}
                if self.pendingQuestions != pending {self.pendingQuestions=pending}
                self.questionTimer=Timer.scheduledTimer(withTimeInterval:2,repeats:false){[weak self] _ in
                    self?.questionTimer=nil
                    self?.checkQuestions()
                }
            }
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
        guard online, data.done[entry.id]==nil, entry.showCheck(at:now),
              let turn=entry.activity?.turn else {return .hidden}
        return data.openedTurns?[entry.id]==turn ? .opened : .unopened
    }
    func checkmark(_ block:TaskBlock)->Checkmark {
        block.items.lazy.map(checkmark).max(by:{$0.rawValue < $1.rawValue}) ?? .hidden
    }
    var marks=[String:Double]()
    var valid=true
    var pendingImport=false
    init(support:URL=home.appendingPathComponent("Library/Application Support/Agent Desk")){
        file=support.appendingPathComponent("tasks.json")
        eventDirectory=support.appendingPathComponent("Events")
        try? FileManager.default.createDirectory(at:support,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        if FileManager.default.fileExists(atPath:file.path) {
            do { data=try JSONDecoder().decode(StateFile.self,from:Data(contentsOf:file)) }
            catch {valid=false;self.error="Cannot read tasks.json. Saving paused to preserve it."}
        }
    }
    func save(){
        guard valid else{return}
        do {try JSONEncoder().encode(data).write(to:file,options:.atomic)}
        catch {self.error="Could not save your task list."}
    }
    func start(){
        watch()
        refresh(true)
        events()
    }
    var lastHook=0.0
    var pending=[String:Int]()
    var discovery:DispatchWorkItem?
    func planSync(_ stamp:Double){
        lastHook=max(lastHook,stamp)
        guard timer==nil else{return}
        let delay=lastHook+180-Date().timeIntervalSince1970
        guard delay>0 else{return}
        timer=Timer.scheduledTimer(withTimeInterval:min(60,delay),repeats:false){[weak self] _ in
            guard let self else{return}
            self.timer=nil
            self.refresh()
            self.planSync(self.lastHook)
        }
    }
    func discover(_ delay:Double=0.15){
        guard discovery==nil,!pending.isEmpty else{return}
        let job=DispatchWorkItem{[weak self] in
            guard let self else{return}
            self.discovery=nil
            guard !self.pending.isEmpty else{return}
            if self.busy {self.discover(0.35);return}
            self.refresh(false,ids:Array(self.pending.keys.prefix(100)))
        }
        discovery=job
        DispatchQueue.main.asyncAfter(deadline:.now()+delay,execute:job)
    }
    func completeLookup(_ ids:[String],_ found:Set<String>){
        guard !ids.isEmpty else{return}
        let delays=[1.0,3,8,20]
        var delay=20.0
        for id in ids {
            let i=pending[id] ?? 0
            if found.contains(id) || i>=delays.count {pending[id]=nil}
            else {pending[id]=i+1;delay=min(delay,delays[i])}
        }
        discover(delay)
    }
    // Hook files and history rows can arrive in any order. Compare send and
    // completion times across the whole batch before marking a reply opened.
    @discardableResult
    func ingest(_ entries:[Entry], promptTimes:[String:Double]=[:])->Int {
        var next=data
        var leftAt:Double?
        func noteSend(_ id:String,_ time:Double?) {
            guard let chat=currentChat, id != chat.id, let time, time > chat.since else {return}
            leftAt=min(leftAt ?? time,time)
        }
        for (id,time) in promptTimes {
            noteSend(id,time)
            next.tasks[id]?.notePrompt(time)
        }
        var changes=0
        for entry in entries {
            noteSend(entry.id,entry.lastPromptAt)
            next.ingest(entry)
            if data.tasks[entry.id] != next.tasks[entry.id] {changes+=1}
        }
        if let chat=currentChat {
            if let entry=next.tasks[chat.id], next.done[chat.id]==nil,
               let reply=entry.activity, entry.status(true,now) == .finished,
               reply.time < (leftAt ?? .infinity) {
                next.markOpened(chat.id,turn:reply.turn)
            }
            if leftAt != nil {currentChat=nil}
        }
        if next != data {data=next}
        return changes
    }
    func refresh(_ force:Bool=false,ids:[String]=[]){
        guard !busy else{if force {pendingImport=true};return};busy=true
        let size=limit,reader=feed
        let legacy = last==nil && ids.isEmpty ? Set(data.tasks.values.filter{$0.lastPromptAt==nil}.map(\.id)) : []
        requests.async {
            let snapshot=try? reader.load(size,force,ids:ids)
            let found=Set(snapshot?.0.map(\.id) ?? [])
            let backfill=snapshot == nil ? [:] : reader.promptTimes(for:legacy.subtracting(found))
            DispatchQueue.main.async {
                self.busy=false
                guard let (list,count)=snapshot else {self.online=false;reader.close();self.feed=Feed();self.completeLookup(ids,[]);self.pendingImport=false;if self.checking {self.finish("Refresh failed")};return}
                self.trusted=count; self.online=true;if ids.isEmpty {self.last=Date()}
                self.completeLookup(ids,found)
                let updates=list.map{ row in
                    var entry=row
                    if entry.activity == nil,let old=self.data.tasks[entry.id]?.activity, old.time >= entry.updated,["PreModelRequest","UserPromptSubmit","PermissionRequest","Stop","Interrupt"].contains(old.event){entry.activity=old}
                    if let old=self.data.tasks[entry.id]?.activity,let fresh=entry.activity,
                        old.turn != fresh.turn,old.time > fresh.time,old.time > entry.updated+1 {entry.activity=old}
                    if let event=self.readEvent(entry.id) {entry.accept(event)}
                    return entry
                }
                let changes=self.ingest(updates,promptTimes:backfill)
                if force && self.checking {self.finish(changes==0 ? "Up to date · \(list.count) checked":"Updated \(changes) of \(list.count) chats")}
                self.events()
                self.tick()
                if size>30 && ids.isEmpty {self.limit=30}
                if self.pendingImport {self.pendingImport=false;self.refresh(true)}
            }
        }
    }
    private func readEvent(_ id:String)->Activity? {
        let url=eventDirectory.appendingPathComponent(id+".json")
        guard let d=try? Data(contentsOf:url) else {return nil}
        return try? JSONDecoder().decode(Activity.self,from:d)
    }
    func events(){
        let time=Date().timeIntervalSince1970
        var updates=[Entry](), prompts=[String:Double]()
        guard let files=try? FileManager.default.contentsOfDirectory(at:eventDirectory,includingPropertiesForKeys:[.contentModificationDateKey]) else{return}
        for url in files where url.pathExtension=="json" {
            let id=url.deletingPathExtension().lastPathComponent
            guard UUID(uuidString:id) != nil,let stamp=try? url.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970,marks[id] != stamp else {continue}
            marks[id]=stamp
            if time-stamp < 180 {planSync(stamp)}
            guard var e=data.tasks[id] else {
                // A new chat can receive a message before it appears in history.
                if let chat=currentChat,stamp>=chat.since {prompts[id]=readEvent(id)?.submittedAt}
                if time-stamp<180 && pending[id]==nil {pending[id]=0;discover()}
                continue
            }
            if let event=readEvent(id) {e.accept(event)}
            if e != data.tasks[id] {updates.append(e)}
            if ["Stop","Interrupt"].contains(e.activity?.event ?? "") && time-stamp<10 {afterEvent()}
        }
        if !updates.isEmpty || !prompts.isEmpty {
            if ingest(updates,promptTimes:prompts)>0 {tick()}
        }
    }
    func phase(_ e:Entry)->Phase {
        let p=e.status(online,now,questionTurn:pendingQuestions[e.id])
        if p.isActive && NSRunningApplication.runningApplications(withBundleIdentifier:"com.openai.codex").isEmpty {return .unknown}
        return p
    }
    func title(_ e:Entry)->String {data.aliases[e.id] ?? e.title}
    func project(_ e:Entry)->String? {e.project.map{data.projects[$0] ?? $0}}
    private static let archiveInterval:TimeInterval=3600
    func ageStamp(_ e:Entry)->Double {
        max(e.lastPromptAt ?? 0,e.activity?.time ?? e.updated,data.restoredAt?[e.id] ?? 0)
    }
    var archivableSelection:Set<String> {
        guard !selection.isEmpty,selected != "done",selected != "settings" else {return []}
        return selection.intersection(blocks().filter{!$0.archived}.flatMap{$0.items.map(\.id)})
    }
    func archive(_ ids:Set<String>){
        var next=data
        for id in ids {
            guard let entry=next.tasks[id],next.done[id]==nil else {continue}
            next.done[id]=entry.activity?.turn ?? ""
            next.restoredAt?[id]=nil
        }
        data=next
        selection.subtract(ids)
    }
    func restore(_ ids:Set<String>){
        var next=data
        var dates=next.restoredAt ?? [:]
        let time=Date().timeIntervalSince1970
        for id in ids where next.tasks[id] != nil {
            next.done[id]=nil
            dates[id]=time
        }
        next.restoredAt=dates
        data=next
        selection.subtract(ids)
    }
    func canDragBack(_ id:String,at time:Double)->Bool {
        guard data.done[id] != nil,let entry=data.tasks[id] else {return false}
        return time-ageStamp(entry)<Self.archiveInterval
    }
    func dragBack(_ ids:Set<String>,at time:Double=Date().timeIntervalSince1970){
        // Undo only the manual archive. Explicit Restore grants a fresh hour.
        let eligible=ids.filter{canDragBack($0,at:time)}
        guard !eligible.isEmpty else {return}
        var next=data
        for id in eligible {next.done[id]=nil}
        data=next
        selection.subtract(eligible)
    }
    func inactive(_ e:Entry)->Bool {
        guard now-ageStamp(e)>=Self.archiveInterval else {return false}
        return !phase(e).isActive
    }
    func summary(_ b:TaskBlock)->Phase {
        b.items.map(phase).min(by:{$0.rawValue<$1.rawValue}) ?? .unknown
    }
    func blocks(menu:Bool=false,newestLast:Bool=false)->[TaskBlock] {
        let key=menu ? "all":selected
        let q=menu ? "":query.trimmingCharacters(in:.whitespacesAndNewlines)
        let rows=data.tasks.values.filter{e in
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
            let aged=items.allSatisfy{data.done[$0.id] != nil || inactive($0)}
            let matches=items.filter{e in
                q.isEmpty || [title(e),e.title,project(e) ?? "",group?.name ?? "",e.path].contains{$0.localizedCaseInsensitiveContains(q)}
            }
            let sections=Dictionary(grouping:matches){aged || data.done[$0.id] != nil}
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
    func move(_ ids:Set<String>,_ group:String?){
        var next=data
        for id in ids where next.tasks[id] != nil {next.membership[id]=group}
        data=next
    }
    func open(_ e:Entry, at time:Double=Date().timeIntervalSince1970, using launch:(URL)->Bool = NSWorkspace.shared.open){
        guard launch(e.url) else {error="Unable to open Codex.";openWindow?();return}
        currentChat=(e.id,time)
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
        let g=Folder(name:name);data.groups.append(g);move(ids,g.id);selected=g.id;query=""
    }
    func alias(_ e:Entry){
        if let s=edit("Local task name",title(e),allowEmpty:true){data.aliases[e.id]=s.isEmpty || s==e.title ? nil:s}
    }
}
