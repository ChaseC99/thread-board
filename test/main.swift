import Foundation
var checks=0
func check(_ ok:Bool,_ name:String){precondition(ok,name);checks+=1}
do {
    let start = Date(timeIntervalSince1970: 86400)
    var carousel = Carousel()
    check(carousel.page.shifted(-1) == .tokens && ActivityPage.tokens.shifted(1) == .today, "carousel wraps both ways")
    carousel.select(.weekly, at: start)
    carousel.pause(true, at: start.addingTimeInterval(25))
    carousel.pause(false, at: start.addingTimeInterval(125))
    check(carousel.deadline.timeIntervalSince(start) == 3700, "hover preserves remaining hour")
    carousel.pause(true, at: start)
    carousel.select(.tokens, at: start.addingTimeInterval(10))
    carousel.pause(false, at: start.addingTimeInterval(20))
    check(carousel.deadline.timeIntervalSince(start) == 3620, "manual navigation restarts hour after hover")

    let now = start.addingTimeInterval(3600)
    let fixture = #"""
    {"data":[{"startedAt":86370,"items":[
      {"type":"userMessage","id":"a","startedAtMs":86370000},
      {"type":"agentMessage","id":"b","startedAtMs":86401000},
      {"type":"userMessage","id":"c","clientId":"1","startedAtMs":86400000},
      {"type":"userMessage","id":"d","clientId":"1","startedAtMs":86400000},
      {"type":"userMessage","id":"e","startedAtMs":90000000},
      {"type":"userMessage","id":"f","startedAtMs":90001000}
    ]}],"nextCursor":"previous"}
    """#
    var chat = DailyMessages(midnight: start, recency: 90000)
    let page = try JSONDecoder().decode(MessagePage.self, from: Data(fixture.utf8))
    check(chat.consume(page, through: now) == nil && chat.times.count == 2, "count follow-ups across midnight and ignore duplicates")
    var activity = DailyActivity(midnight: start)
    activity.add(chat, project: "First")
    activity.add(chat, project: "Duplicate")
    check(activity.chats == 1 && activity.totals(through: now).first == 1 && activity.totals(through: now).last == 1, "shared chat and day endpoints")
    for index in 2...6 {
        let message = DailyMessages(midnight: start, recency: 90000, times: ["extra-\(index)": now])
        activity.add(message, project: String(index))
    }
    let lanes = activity.lanes(through: now)
    check(lanes.count == 4 && lanes.first?.count == 2 && lanes.last?.count == 3, "combine smaller projects")
    check(lanes.map(\.count).reduce(0,+) == activity.totals(through: now).reduce(0,+), "project and day totals agree")

    let usage = TokenActivity(summary: nil, dailyUsageBuckets: [.init(startDate:"1970-01-02", tokens:123)])
    let days = usage.heatmap(through: now, timeZone: TimeZone(secondsFromGMT:0)!)
    check(days.count == 117 && days.last?.intensity == 1 && days.first?.tokens == 0, "heatmap runs from Monday through today")
    check(usage.heatmap(through: now, timeZone: TimeZone(secondsFromGMT:-28800)!).last?.tokens == 0, "heatmap matches local calendar label")

    var history = WeeklyHistory(reset: Date(timeIntervalSince1970: 604800))
    func log(_ time: String, _ value: Int, reset: Int = 604800, limit: String = "codex") -> String {
        #"{"timestamp":"1970-01-02T\#(time)Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"\#(limit)","secondary":{"window_minutes":10080,"used_percent":\#(value),"resets_at":\#(reset)}}}}"#
    }
    let rows = ["bad JSON", log("00:40:00.015", 12), log("00:15:00", 10), log("00:45:00", 99, reset: 123),
                log("00:46:00", 97, limit:"other"), log("00:47:00", 101), log("01:00:00", 13), log("01:01:00", 14)]
    history.consume(Data(rows.joined(separator:"\n").utf8), through: now)
    check(history.samples.map(\.used) == [12,13], "latest per hour for this reset and limit only")
}
var a=Entry(id:UUID().uuidString,title:"One",path:"/a/A",updated:1)
let other=Entry(id:UUID().uuidString,title:"Two",path:"/b/B",updated:1,activity:.init(turn:"1",event:"completed",time:10),lastPromptAt:8)
check(a.status(true,10) == .unknown,"empty")
a.accept(.init(turn:"1",event:"UserPromptSubmit",time:2))
check(a.status(true,6) == .running,"running")
check(a.status(false,6) == .unknown,"disconnected")
check(a.status(true,950) == .unknown,"stale")
do {
    func page(_ rows:String) throws -> QuestionPage {
        try JSONDecoder().decode(QuestionPage.self,from:Data("{\"data\":[\(rows)]}".utf8))
    }
    let card = #"{"turnId":"1","item":{"id":"card","type":"agentMessage","delivery":"async","questions":[{"title":"Choose","options":["A","B"]}]}}"#
    let reply = #"{"turnId":"1","item":{"id":"reply","type":"userMessage","content":[{"type":"text","text":"A"}]}}"#
    let work = #"{"turnId":"1","item":{"id":"work","type":"commandExecution"}}"#
    let message = #"{"turnId":"1","item":{"id":"message","type":"agentMessage","text":"Continue?","questions":null}}"#
    let otherTurn = #"{"turnId":"2","item":{"id":"other","type":"userMessage"}}"#
    var cursor=QuestionCursor(turn:"1")
    cursor.apply(try page(message))
    check(!cursor.waiting,"ordinary text does not trigger a hand")
    cursor.apply(try page(card+","+work))
    check(cursor.waiting && cursor.lastID=="work","question stays visible while tools run")
    cursor.apply(try page(otherTurn))
    cursor.apply(try page(""))
    check(cursor.waiting && cursor.lastID=="work","other turns and empty polls cannot clear a card")
    check(a.status(true,6,questionTurn:cursor.turn) == .input,"immediate question hand")
    check(a.status(true,6,questionTurn:"old") == .running,"late question from old turn ignored")
    check(a.status(false,6,questionTurn:cursor.turn) == .unknown,"offline hides question")
    var done=a
    done.accept(.init(turn:"1",event:"Stop",time:8))
    check(done.status(true,9,questionTurn:cursor.turn) == .finished,"completion wins over late input status")
    cursor.apply(try page(reply))
    check(!cursor.waiting,"reply clears the hand")
    var reopened=QuestionCursor(turn:"1")
    reopened.apply(try page(reply+","+work+","+card))
    check(!reopened.waiting && reopened.lastID=="reply","newest-first history does not revive answered cards")
    reopened.apply(try page(card))
    check(reopened.waiting,"another card raises the hand again")
}
a.accept(.init(turn:"1",event:"PermissionRequest",time:5))
check(a.status(true,6,questionTurn:"1") == .input,"a question takes priority over a permission check")
let showAt=5+Activity.approvalDelay
check(a.status(true,showAt-0.01) == .running,"keep spinner during automatic review")
check(a.status(true,showAt) == .attention,"unresolved approval")
check(a.status(false,showAt) == .unknown,"no approval while offline")
check(a.status(true,360) == .unknown,"expiry")
var automatic=a
automatic.accept(.init(turn:"1",event:"PreModelRequest",time:14))
check(automatic.status(true,showAt) == .running,"resumed activity cancels pending approval")
automatic.accept(.init(turn:"1",event:"PermissionRequest",time:5))
check(automatic.activity?.event=="PreModelRequest","old permission event cannot reappear")
automatic.accept(.init(turn:"1",event:"PermissionRequest",time:15))
check(automatic.status(true,showAt) == .running,"new request gets its own delay")
automatic.accept(.init(turn:"1",event:"Interrupt",time:16))
check(automatic.status(true,40) == .stopped,"interrupt cancels approval")
a.accept(.init(turn:"1",event:"Stop",time:9))
a.accept(.init(turn:"1",event:"PermissionRequest",time:8))
check(a.status(true,showAt) == .finished,"stop cancels approval")
a.accept(.init(turn:"1",event:"inProgress",time:2))
check(a.status(true,10) == .finished,"history race")
check(a.lastPromptAt==2,"approval and completion preserve the submission time")
var db=StateFile()
db.ingest(a);db.done[a.id]="1";db.ingest(a)
check(db.done[a.id] != nil,"same turn")
a.accept(.init(turn:"2",event:"UserPromptSubmit",time:10));db.ingest(a)
check(db.done.isEmpty,"restore")
db.resurface=false;db.done[a.id]="2"
a.accept(.init(turn:"3",event:"Interrupt",time:100));db.ingest(a)
check(db.done[a.id] != nil && a.status(true,110) == .stopped,"interrupt")
db.aliases[a.id]="Test";db.groups=[Folder(name:"Both")];db.ingest(other)
let json=try JSONEncoder().encode(db)
let restored=try JSONDecoder().decode(StateFile.self,from:json)
check(restored == db,"persistence")
check(a.url.absoluteString=="codex://threads/"+a.id,"link")
let d=Desk();d.valid=false;d.online=true;d.now=100
do {
    let root=home.appendingPathComponent("Documents/Codex").path
    func chat(_ path:String)->Entry {
        Entry(id:UUID().uuidString,title:"Example",path:path,updated:1)
    }
    let loose=chat(root+"/2026-12-23/are")
    let project=chat("/work/2026-12-23/are")
    check(loose.project == nil && chat(root+"/2026-12-22/peo/").project == nil,"dated Codex chat folders")
    check(chat(root+"/2026-12-22/longer-name").project == nil,"chat folder length is irrelevant")
    check(chat(root+"/work/peo").project == "peo","ordinary folder inside Codex")
    check(chat(loose.path+"/repo").project == "repo","nested project inside a chat folder")
    d.data=StateFile()
    d.data.ingest(loose)
    check(d.data.projectNames.isEmpty,"no generated folders in project settings")
    d.data.ingest(project)
    d.data.projects["are"]="Real project"
    check(d.project(loose) == nil && d.project(project) == "Real project","aliases only apply to projects")
    d.data.hidden=["are"]
    check(d.blocks().map(\.id)==[loose.id],"a hidden project cannot hide a chat with the same folder name")
}
d.data=db
d.move([a.id,other.id],db.groups[0].id)
check(d.blocks(menu:true).first?.group == nil,"single")
d.data.done=[:]
check(d.blocks(menu:true).first?.items.count==2,"group")
d.query="test"
check(d.blocks().first?.items.count==1,"alias search")
d.query="";d.data.hidden=["A"]
check(d.blocks().first?.items.first?.id==other.id,"filter")
d.data.hidden=[]
var earlier=other
for event in ["PreModelRequest","PermissionRequest","Stop","Interrupt"] {
    earlier.accept(Activity(turn:"t",event:event,time:100))
    d.data.ingest(earlier)
    check(d.blocks()[0].items.map(\.id)==[a.id,other.id],"group order through "+event)
    check(d.blocks(newestLast:true)[0].items.map(\.id)==[other.id,a.id],"narrow group order through "+event)
}
d.move([other.id],nil)
check(d.blocks().map(\.id)==[db.groups[0].id,other.id],"group placed by latest prompt")
check(d.blocks(menu:true).map(\.id)==[a.id,other.id],"menu order")
earlier.accept(Activity(turn:"t",event:"UserPromptSubmit",time:101))
d.data.ingest(earlier)
check(d.blocks(menu:true).map(\.id)==[other.id,a.id],"follow-up moves thread first")
check(d.blocks(newestLast:true).last?.id==other.id,"follow-up moves thread to the bottom of the narrow board")
d.data.ingest(other)
check(d.data.tasks[other.id]?.lastPromptAt==101,"older history cannot undo a send")
var finished=a
finished.activity=Activity(turn:"new",event:"completed",time:125)
finished.accept(Activity(turn:"new",event:"Stop",time:124,promptAt:110))
check(finished.lastPromptAt==110 && finished.activity?.event=="completed","coalesced hooks after completion")
d.data.ingest(finished)
check(d.blocks().first?.group==db.groups[0],"newest group first")
var missing=other
missing.lastPromptAt=nil;missing.updated=200
d.data.ingest(missing)
check(d.blocks(menu:true).map(\.id)==[a.id,other.id],"missing prompt time on refresh")
var tied=other
tied.lastPromptAt=110;d.data.ingest(tied)
check(d.blocks(menu:true).map(\.id)==[a.id,other.id].sorted(),"stable order for tied sends")
var recent=other
check(recent.showCheck(at:11),"read tasks still show")
check(recent.showCheck(at:3609.99),"recent")
check(!recent.showCheck(at:3610),"one hour cutoff")
d.online=true; d.now=11;d.data.done=[:]
d.data.ingest(recent)
check(d.checkmark(recent) == .unopened,"green on completion")
d.open(recent,using:{_ in false})
check(!d.isCurrent(recent),"a failed open does not highlight a chat")
check(d.checkmark(recent) == .unopened,"failed launch keeps check green")
d.open(recent,using:{$0 == recent.url})
check(d.checkmark(recent) == .opened,"gray after successful launch")
let openedState=try JSONEncoder().encode(d.data)
d.data=try JSONDecoder().decode(StateFile.self,from:openedState)
var fromHistory=recent
fromHistory.activity=Activity(turn:"1",event:"Stop",time:10.5)
d.data.ingest(fromHistory)
check(d.checkmark(fromHistory) == .opened,"opening survives relaunch and history reconciliation")
var second=recent
second.id=UUID().uuidString
d.data.ingest(second)
let pair=TaskBlock(group:nil,items:[recent,second])
check(d.checkmark(pair) == .unopened,"one unseen response keeps group green")
d.open(second,using:{_ in true})
check(d.checkmark(pair) == .opened,"group turns gray after all are opened")
var nextTurn=recent
nextTurn.activity=Activity(turn:"2",event:"PreModelRequest",time:11)
d.data.ingest(nextTurn)
d.open(nextTurn,at:11,using:{_ in true})
check(d.isCurrent(nextTurn) && !d.isCurrent(second),"highlight follows the last opened chat even while running")
nextTurn.activity=Activity(turn:"2",event:"Stop",time:12)
d.ingest([nextTurn])
d.now=13
check(d.checkmark(nextTurn) == .opened,"a running chat finishes gray while current")
do {
    let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let events=root.appendingPathComponent("Events")
    try FileManager.default.createDirectory(at:events,withIntermediateDirectories:true)
    defer {try? FileManager.default.removeItem(at:root)}
    let board=Desk(support:root)
    board.online=true
    board.now=50
    board.ingest([recent,second])
    board.open(recent,at:12,using:{_ in true})
    var current=recent, elsewhere=second
    current.accept(.init(turn:"follow-up",event:"UserPromptSubmit",time:13))
    board.ingest([current])
    elsewhere.accept(.init(turn:"old",event:"Stop",time:14,promptAt:11))
    board.ingest([elsewhere])
    board.open(elsewhere,at:15,using:{_ in false})
    check(board.isCurrent(current) && !board.isCurrent(elsewhere),"same-chat sends, stale hooks and failed launches preserve the highlight")
    current.accept(.init(turn:"follow-up",event:"Stop",time:16,promptAt:13))
    board.ingest([current])
    check(board.checkmark(current) == .opened,"same-chat sends, delayed events and failed launches keep the current chat")
    check(board.checkmark(elsewhere) == .unopened,"background replies stay green")
    elsewhere.accept(.init(turn:"new",event:"UserPromptSubmit",time:17))
    board.ingest([elsewhere])
    check(!board.isCurrent(current) && !board.isCurrent(elsewhere),"sending elsewhere clears the highlight")
    check(board.checkmark(current) == .opened,"sending elsewhere preserves earlier gray replies")
    current.accept(.init(turn:"later",event:"Stop",time:19,promptAt:18))
    elsewhere.accept(.init(turn:"new",event:"Stop",time:20))
    board.ingest([current,elsewhere])
    check(board.checkmark(current) == .unopened && board.checkmark(elsewhere) == .unopened,"sending elsewhere clears focus without picking a new chat")

    board.open(current,at:21,using:{_ in true})
    board.open(elsewhere,at:22,using:{_ in true})
    current.activity = .init(turn:"background",event:"completed",time:23)
    elsewhere.activity = .init(turn:"history",event:"completed",time:24)
    board.ingest([current,elsewhere])
    check(board.checkmark(current) == .unopened && board.checkmark(elsewhere) == .opened,"only the last successful click gets gray history replies")
    current.accept(.init(turn:"another",event:"Stop",time:27,promptAt:25))
    elsewhere.activity = .init(turn:"late",event:"completed",time:26)
    board.ingest([elsewhere,current])
    check(board.checkmark(elsewhere) == .unopened,"coalesced send clears focus before a later completion in the same batch")
    board.open(current,at:28,using:{_ in true})
    current.activity = .init(turn:"early",event:"completed",time:29)
    elsewhere.lastPromptAt=30
    board.ingest([elsewhere,current])
    check(board.checkmark(current) == .opened,"a reply before a history-only send stays gray regardless of row order")
    current.activity = .init(turn:"late",event:"completed",time:31)
    board.ingest([current])
    check(board.checkmark(current) == .unopened,"history-only send cleared focus")
    board.open(current,at:32,using:{_ in true})
    func writeHook(_ id:String,_ activity:Activity) throws {
        try JSONEncoder().encode(activity).write(to:events.appendingPathComponent(id+".json"),options:.atomic)
    }
    let stamp=Date().timeIntervalSince1970
    try writeHook(current.id,.init(turn:"live",event:"Stop",time:stamp-3,promptAt:stamp-4))
    board.events()
    let live=board.data.tasks[current.id]!
    check(live.activity?.turn=="live" && board.checkmark(live) == .opened,"a live completion finishes gray in the current chat")
    let relaunched=Desk(support:root)
    relaunched.online=true
    check(!relaunched.isCurrent(live),"relaunch clears the highlight")
    check(relaunched.checkmark(live) == .opened,"automatic gray checkmarks persist")
    var later=live
    later.accept(.init(turn:"later",event:"Stop",time:stamp-2))
    relaunched.ingest([later])
    check(relaunched.checkmark(later) == .unopened,"the current chat resets on relaunch")
    let unknown=UUID().uuidString
    try writeHook(unknown,.init(turn:"new",event:"PreModelRequest",time:stamp,promptAt:stamp-2))
    try writeHook(current.id,.init(turn:"after",event:"Stop",time:stamp-1))
    board.events()
    let after=board.data.tasks[current.id]!
    check(after.activity?.turn=="after" && board.checkmark(after) == .unopened && board.data.tasks[unknown]==nil,"new chat clears focus before history discovery")
}
d.now=3612
check(d.checkmark(pair) == .hidden && d.checkmark(nextTurn) == .hidden,"both check colors expire")
d.now=13
d.archive([recent.id])
check(d.checkmark(recent) == .hidden,"dismissed")
recent.activity=Activity(turn:"2",event:"unconfirmed",time:11)
recent.accept(Activity(turn:"2",event:"PreModelRequest",time:12))
check(recent.status(true,13) == .running,"active despite missing end")
recent.accept(Activity(turn:"2",event:"Stop",time:14))
check(recent.showCheck(at:15),"stopped normally")
d.online=false
check(d.checkmark(second) == .hidden,"offline")
let clock=Desk()
clock.valid=false
clock.online=true
clock.data=StateFile()
var waiting=other
let time=Date().timeIntervalSince1970
waiting.activity=Activity(turn:"pending",event:"PermissionRequest",time:time)
clock.data.ingest(waiting)
clock.tick()
check(abs(clock.pulse!.fireDate.timeIntervalSince1970-time-Activity.approvalDelay)<0.5,"wake when approval delay ends")
clock.pulse?.invalidate()
d.planSync(Date().timeIntervalSince1970-200)
check(d.timer==nil,"no idle polling")
d.planSync(Date().timeIntervalSince1970)
check(d.timer != nil,"resume after hook")
d.timer?.invalidate()
print(checks,"checks passed")
let f=Feed()
let (entries,n)=try f.load(30,true)
print("History",entries.count,"trusted",n)
check(entries.count>0,"history")
check(entries.contains{$0.lastPromptAt != nil},"history includes prompt times")
let (one,_)=try f.load(30,true,ids:[entries[0].id])
check(one.count==1 && one[0].id==entries[0].id,"targeted discovery")
let backfill=f.promptTimes(for:[one[0].id])
check(backfill.count==1 && backfill[one[0].id]==one[0].lastPromptAt,"saved thread timestamp lookup")
print("Targeted discovery passed")
f.close()



d.online=true;d.now=4000
check(d.inactive(other),"old task")
var fresh=other;fresh.activity=Activity(turn:"b",event:"Stop",time:3900)
check(!d.inactive(fresh),"recent task")
var run=fresh;run.activity=Activity(turn:"c",event:"UserPromptSubmit",time:3950)
var alert=run;alert.activity=Activity(turn:"d",event:"PermissionRequest",time:3960)
if d.phase(run) == .running {
    check(d.summary(TaskBlock(group:nil,items:[other,run])) == .running,"running first")
    check(d.summary(TaskBlock(group:nil,items:[run,alert,fresh])) == .attention,"approval first")
}
check(UsageWindow.parse(["rateLimits":["primary":["usedPercent":21,"windowDurationMins":10080]]]).first?.remaining==79,"usage")
let epoch=Date(timeIntervalSince1970:0)
let week=UsageWindow(id:"Weekly",remaining:79,reset:epoch.addingTimeInterval(604800),minutes:10080)
check(abs(week.elapsed(epoch.addingTimeInterval(86400))! - 1.0/7.0)<0.00001,"one day tick")
check(week.countdown(epoch.addingTimeInterval(86400))=="79% remaining, resets in 6d 0h","countdown")
check(week.limitLabel == "Weekly limit" && week.timeUntilReset(at: epoch.addingTimeInterval(83*3600)) == "3d 13h", "weekly usage detail")
let shortLimit = UsageWindow(id:"5 hours",remaining:100,reset:epoch.addingTimeInterval(3900),minutes:300)
check(shortLimit.limitLabel == "5-hour limit" && shortLimit.timeUntilReset(at: epoch) == "1h 5m", "short usage window")
check(shortLimit.timeUntilReset(at: epoch.addingTimeInterval(3600)) == "5m", "reset within an hour")
check(shortLimit.timeUntilReset(at: epoch.addingTimeInterval(3899)) == "<1m", "imminent reset")
check(shortLimit.countdown(epoch.addingTimeInterval(3900)) == "Refreshing usage…", "expired usage window")
let noReset = UsageWindow(id:"Primary",remaining:40,reset:nil,minutes:nil)
check(noReset.timeUntilReset(at: epoch) == nil && noReset.countdown(epoch) == "40% remaining", "no reset time")
d.data=StateFile();d.data.ingest(other);d.selected="done"
check(d.blocks().first?.archived==true,"auto archive")
d.archive([other.id])
check(d.blocks().count==1 && d.blocks()[0].archived,"no duplicate")
d.restore([other.id])
check(d.blocks().isEmpty,"restored")
d.selected="all";check(!d.blocks()[0].archived,"restored above Older")
do {
    d.data=StateFile()
    var active=Entry(id:UUID().uuidString,title:"Active",path:"/a",updated:3850)
    active.accept(Activity(turn:"live",event:"UserPromptSubmit",time:3850))
    d.data.ingest(active)
    d.data.ingest(other)
    let group=Folder(name:"Pair")
    d.data.groups=[group]
    d.move([active.id,other.id],group.id)
    d.query=other.title
    check(d.blocks().first?.archived==false,"search preserves a recent group's section")
    d.query=""
    d.selection=[active.id]
    d.archive([active.id,"missing"])
    check(d.selection.isEmpty && d.data.done==[active.id:"live"],"archive only known rows and clear selection")
    check(d.data.membership[active.id]==group.id,"archive preserves group")
    check(d.blocks().count==1 && d.blocks()[0].items.count==2 && d.blocks()[0].archived,"manual and idle threads share Older")
    check(d.blocks(menu:true).first?.archived==true,"menu uses the same section")
    d.selected="done"
    check(d.blocks().flatMap{$0.items.map(\.id)}==[active.id,other.id],"Archive matches Older in send order")
    d.restore([other.id])
    d.selected="all"
    check(d.blocks().map(\.archived)==[false,true] && Set(d.blocks().map(\.id)).count==2,"split a group across sections")
    d.archive([active.id,other.id])
    check(d.data.done.count==2,"archive a selection")
    d.data=try JSONDecoder().decode(StateFile.self,from:JSONEncoder().encode(d.data))
    active.accept(Activity(turn:"live",event:"PreModelRequest",time:3980,promptAt:3850))
    d.data.ingest(active)
    check(d.data.done[active.id] != nil,"later activity with the old send time stays archived")
    active.accept(Activity(turn:"live",event:"UserPromptSubmit",time:3990))
    d.data.ingest(active)
    check(d.data.done[active.id]==nil && !d.blocks()[0].archived,"same-turn follow-up restores")
    d.archive([active.id])
    active.accept(Activity(turn:"live",event:"Stop",time:3999,promptAt:3995))
    d.data.ingest(active)
    check(d.data.done[active.id]==nil,"follow-up preserved across coalesced hooks restores")
    d.data.membership=[:]
    var history=other
    history.lastPromptAt=3998
    d.data.ingest(history)
    check(d.data.done.isEmpty && d.blocks().allSatisfy{!$0.archived},"history-only send restores even with stale status")
    d.archive([active.id,other.id])
    d.restore([active.id,other.id])
    check(d.data.done.isEmpty && d.blocks().allSatisfy{!$0.archived},"restore a selection")
}
do {
    d.data=StateFile()
    d.selected="all"
    d.now=5000
    let recent=Entry(id:UUID().uuidString,title:"Recent",path:"/a",updated:1401,lastPromptAt:1401)
    let expired=Entry(id:UUID().uuidString,title:"Expired",path:"/b",updated:1400,lastPromptAt:1400)
    let newer=Entry(id:UUID().uuidString,title:"Newer",path:"/c",updated:4700,lastPromptAt:4700)
    for item in [recent,expired,newer] {d.data.ingest(item)}
    let group=Folder(name:"Test")
    d.data.groups=[group]
    d.move([recent.id],group.id)
    d.selection=[recent.id,expired.id,newer.id]
    check(d.archivableSelection==[recent.id,newer.id],"archive shortcut skips automatically aged rows")
    d.archive(d.archivableSelection)
    check(d.archivableSelection.isEmpty && d.data.done.count==2,"archive shortcut only applies once")
    check(d.blocks().allSatisfy(\.archived),"last recent thread can be archived")
    check(d.canDragBack(recent.id,at:5000),"eligible just before timeout")
    check(!d.canDragBack(recent.id,at:5001),"ineligible at timeout")
    check(!d.canDragBack(expired.id,at:5000),"automatic archive cannot be dragged back")
    d.selection=[recent.id,newer.id,expired.id]
    d.dragBack(d.selection,at:5000)
    check(d.data.done.isEmpty && d.selection==[expired.id],"multi-drag restores only eligible threads")
    check(d.data.membership[recent.id]==group.id && d.data.restoredAt==nil,"drag preserves group and original timer")
    check(d.blocks().map{$0.items[0].id}==[newer.id,recent.id,expired.id],"drag preserves send order")
    check(d.blocks(newestLast:true).map{$0.items[0].id}==[expired.id,recent.id,newer.id],"narrow board places Older above recent threads after a drag")
    d.now=5001
    check(d.blocks().filter(\.archived).count==2,"restored thread ages out on its original deadline")
    d.archive([recent.id])
    d.dragBack([recent.id,"missing",newer.id],at:5001)
    check(d.data.done[recent.id] != nil && d.data.restoredAt==nil,"expired, unknown and already active rows are untouched")
    d.selection=[newer.id]
    d.selected="done"
    check(d.archivableSelection.isEmpty,"no archive shortcut in Archive")
    d.selected="settings"
    check(d.archivableSelection.isEmpty,"no archive shortcut in Settings")
    d.selected="all"
    check(d.archivableSelection==[newer.id],"single-selection archive shortcut")
}
let meter=Feed()
let snapshot=try meter.readUsage()
print("Usage",snapshot.0.map{($0.id,$0.remaining)},"Total checks",checks)
meter.close()
