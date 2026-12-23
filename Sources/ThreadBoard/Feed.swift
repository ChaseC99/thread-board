import Foundation
typealias Dict = [String:Any]
struct Activity:Codable,Equatable {
    var turn:String, event:String, time:Double
    var promptAt:Double?
    var submittedAt:Double? {event=="UserPromptSubmit" ? time:promptAt}

    // PermissionRequest also fires for automatic reviews. Keep showing progress
    // until the request has gone this long without a newer event.
    static let approvalDelay: TimeInterval = 12
    var approvalAt: Double? {
        event == "PermissionRequest" ? time + Self.approvalDelay : nil
    }
}
struct Entry:Identifiable,Codable,Equatable {
    var id:String, title:String, path:String, updated:Double
    var activity:Activity?
    var lastPromptAt:Double?
    mutating func notePrompt(_ time:Double?) {
        if let time, time > (lastPromptAt ?? 0) {lastPromptAt=time}
    }
    func showCheck(at now:Double)->Bool {
        guard let a=activity, status(true,now) == .finished else{return false}
        return now >= a.time && now-a.time < 3600
    }
    private static let codexRoot = URL.documentsDirectory.appending(path:"Codex",directoryHint:.isDirectory).path + "/"
    var project:String? {
        // Codex gives chats outside projects a dated working directory.
        if path.hasPrefix(Self.codexRoot),
           path.dropFirst(Self.codexRoot.count).wholeMatch(of: #/[0-9]{4}-[0-9]{2}-[0-9]{2}/[^/]+/?/#) != nil {
            return nil
        }
        return URL(filePath:path,directoryHint:.isDirectory).lastPathComponent
    }
    var url:URL { URL(string:"codex://threads/"+id)! }
    func status(_ online:Bool, _ now:Double, questionTurn:String?=nil)->Phase {
        guard online, let a=activity else {return .unknown}
        if let ready=a.approvalAt {
            if questionTurn == a.turn && now-a.time < 300 {return .input}
            if now < ready {return .running}
            return now-a.time < 300 ? .attention : .unknown
        }
        switch a.event {
        case "Stop","completed":return .finished
        case "failed","interrupted","Interrupt":return .stopped
        case "UserPromptSubmit","PreModelRequest","inProgress":
            guard now-a.time < 900 else {return .unknown}
            return questionTurn == a.turn ? .input : .running
        default:return .unknown
        }
    }
    mutating func accept(_ a:Activity) {
        // A prompt can arrive after history has already established the final status.
        notePrompt(a.submittedAt)
        if let b=activity {
            if b.turn==a.turn {
                if ["failed","interrupted","completed"].contains(b.event) {return}
                if a.event=="PermissionRequest" && (b.time > a.time || b.event=="Stop" || b.event=="Interrupt") {return}
                if a.event=="inProgress" && b.event != "inProgress" {return}
                if a.event=="completed" && b.event=="Interrupt" {return}
            } else if b.time > a.time {return}
        }
        activity=a
    }
}
enum Phase:Int {
    case input,attention,running,finished,stopped,unknown
    var isActive:Bool {self == .input || self == .attention || self == .running}
    var label:String {["Needs input","Review request","Running","Finished","Stopped","Unknown"][rawValue]}
}

// Decode only the fields needed to recognize a question card and its reply.
// Message text, options, answers, tool arguments and output are skipped.
struct QuestionPage: Decodable {
    struct Row: Decodable {
        struct Item: Decodable {
            struct Question: Decodable {}
            let id: String
            let type: String
            let questions: [Question]?
        }
        let turnId: String
        let item: Item
    }
    let data: [Row]
}

struct QuestionCursor {
    let turn: String
    var lastID: String?
    var waiting = false

    // Apply items in chronological order. Work can continue while a card is open.
    mutating func consume(_ rows: [QuestionPage.Row]) {
        for row in rows where row.turnId == turn {
            lastID = row.item.id
            if row.item.type == "userMessage" {waiting = false}
            if row.item.type == "agentMessage", row.item.questions?.isEmpty == false {waiting = true}
        }
    }
    mutating func apply(_ page: QuestionPage) {
        if lastID == nil {consume(page.data.reversed())}
        else {consume(page.data)}
    }
}

enum Failure:Error { case offline,unsupported }
final class Feed {
    let process=Process(), input=Pipe(), output=Pipe()
    var buffer=Data(), serial=0
    func start() throws {
        let paths=["/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex","/Applications/Codex.app/Contents/Resources/codex","/opt/homebrew/bin/codex","/usr/local/bin/codex"]
        guard let path=paths.first(where:{FileManager.default.isExecutableFile(atPath:$0)}) else {throw Failure.offline}
        process.executableURL=URL(fileURLWithPath:path)
        process.currentDirectoryURL=FileManager.default.homeDirectoryForCurrentUser
        process.arguments=["app-server","--disable","remote_control","--listen","stdio://"]
        process.standardInput=input;process.standardOutput=output;process.standardError=FileHandle.nullDevice
        try process.run()
        _ = try request("initialize",["clientInfo":["name":"agent_desk","version":"1.0.0"]])
        try send(["method":"initialized"])
    }
    func close(){try? input.fileHandleForWriting.close();if process.isRunning {process.terminate()}}
    func send(_ obj:Dict)throws {
        var data=try JSONSerialization.data(withJSONObject:obj);data.append(10)
        try input.fileHandleForWriting.write(contentsOf:data)
    }
    func response(_ method:String,_ params:Dict)throws->Data {
        struct ResponseID:Decodable {let id:Int}
        serial+=1
        let timeout=DispatchWorkItem { [weak self] in if let p=self?.process,p.isRunning {p.terminate()} }
        DispatchQueue.global().asyncAfter(deadline:.now()+12,execute:timeout)
        defer {timeout.cancel()}
        try send(["id":serial,"method":method,"params":params])
        while true {
            while !buffer.contains(10) {
                let d=output.fileHandleForReading.availableData
                guard !d.isEmpty,buffer.count<32000000 else {throw Failure.offline}
                buffer.append(d)
            }
            let i=buffer.firstIndex(of:10)!
            let line=buffer.prefix(upTo:i);buffer.removeSubrange(...i)
            guard (try? JSONDecoder().decode(ResponseID.self,from:line))?.id == serial else {continue}
            return line
        }
    }
    func request(_ method:String,_ params:Dict)throws->Dict {
        let line=try response(method,params)
        guard let o=try JSONSerialization.jsonObject(with:line) as? Dict,
              let result=o["result"] as? Dict else {throw Failure.unsupported}
        return result
    }

    private var questionCursors = [String:QuestionCursor]()
    private func questionPage(_ id:String, _ cursor:QuestionCursor) throws -> QuestionPage {
        struct Reply:Decodable {let result:QuestionPage?}
        var params:Dict = ["threadId":id,"turnId":cursor.turn,"limit":24,
                           "sortDirection":cursor.lastID == nil ? "desc":"asc","deferOutput":Dict()]
        if let last=cursor.lastID {params["cursor"]=["type":"item","itemId":last]}
        let line=try response("thread/items/list",params)
        guard let page=try JSONDecoder().decode(Reply.self,from:line).result else {throw Failure.unsupported}
        return page
    }
    // Only poll known local chats. Start at the newest items, then ask for
    // changes after the last item. Cursors never go into the saved task file.
    func pendingQuestions(_ turns:[String:String]) -> [String:String] {
        questionCursors=questionCursors.filter {turns[$0.key] == $0.value.turn}
        for (id,turn) in turns where cache[id] != nil && process.isRunning {
            var cursor=questionCursors[id] ?? QuestionCursor(turn:turn)
            do {
                cursor.apply(try questionPage(id,cursor))
                questionCursors[id]=cursor
            } catch Failure.unsupported {
                // An anchor can disappear when a turn is rewritten.
                questionCursors[id]=nil
            } catch {continue}
        }
        return questionCursors.compactMapValues {$0.waiting ? $0.turn : nil}
    }
    var cache=[String:Entry]()
    var cachedTrust = -1
    var messageCache = [String:DailyMessages]()
    func threads(_ limit:Int,ids:[String])throws->[Dict] {
        var options:Dict=["currentAccountOnly":true,"useStateDbOnly":true,"limit":limit,"sortKey":"recency_at","archived":false,"sourceKinds":["vscode","appServer","cli"]]
        if !ids.isEmpty {options["includedThreadIds"]=ids;options["limit"]=ids.count}
        let r=try request("thread/list",options)
        guard let rows=r["data"] as? [Dict] else {throw Failure.offline}
        return rows
    }
    // Fill in older saved rows without loading their turns or importing more chats.
    func promptTimes(for ids:Set<String>)->[String:Double] {
        var times=[String:Double]()
        var remaining=ids
        while !remaining.isEmpty {
            let batch=Array(remaining.prefix(100))
            guard let rows=try? threads(batch.count,ids:batch) else {break}
            for row in rows {
                if let id=row["id"] as? String, let time=row["recencyAt"] as? Double {times[id]=time}
            }
            remaining.subtract(batch)
        }
        return times
    }
    func load(_ limit:Int, _ force:Bool, ids:[String]=[])throws->([Entry],Int) {
        if !process.isRunning {try start()}
        let rows=try threads(limit,ids:ids)
        var entries=[Entry]()
        for row in rows {
            guard let id=row["id"] as? String,UUID(uuidString:id) != nil,let path=row["cwd"] as? String,let stamp=row["updatedAt"] as? Double else {continue}
            let title=(row["name"] as? String)?.trimmingCharacters(in:.whitespacesAndNewlines)
            let short=String((title ?? "").prefix(100)).components(separatedBy:"\n")[0]
            var e=Entry(id:id,title:short.isEmpty ? "Chat · "+id.suffix(6) : short,path:path,updated:stamp)
            // Recency includes follow-up messages sent during the same turn.
            e.lastPromptAt=row["recencyAt"] as? Double
            if let old=cache[id],old.updated==stamp,!force,old.status(true,Date().timeIntervalSince1970) == .finished {
                e.activity=old.activity
                e.lastPromptAt=e.lastPromptAt ?? old.lastPromptAt
            } else {
                do {
                    let result=try request("thread/turns/list",["threadId":id,"limit":1,"itemsView":"notLoaded"])
                    if let t=(result["data"] as? [Dict])?.first,let turn=t["id"] as? String,let status=t["status"] as? String {
                        // A separate server can label an active desktop turn interrupted, without an end time.
                        let end=t["completedAt"] as? Double
                        let start=t["startedAt"] as? Double
                        e.lastPromptAt=e.lastPromptAt ?? start
                        let event=(status=="interrupted" && end==nil) ? "unconfirmed":status
                        e.activity=Activity(turn:turn,event:event,time:end ?? start ?? stamp)
                    }
                } catch Failure.unsupported {}
            }
            cache[id]=e;entries.append(e)
        }
        if !force && cachedTrust==5 {return (entries,cachedTrust)}
        var trusted = -1
        if let result=try? request("hooks/list",["cwds":[]]),let d=result["data"] as? [Dict],let hooks=d.first?["hooks"] as? [Dict] {
            trusted=hooks.filter{($0["command"] as? String)?.contains("Agent Desk.app/Contents/MacOS/Observe") == true && $0["trustStatus"] as? String == "trusted" && $0["enabled"] as? Bool == true}.count
        }
        cachedTrust=trusted;return (entries,trusted)
    }
}



struct UsageWindow:Identifiable {
    var id:String
    var remaining:Int
    var reset:Date?
    var minutes:Int?
    var limitLabel: String {
        switch minutes {
        case 10080: "Weekly limit"
        case 1440: "Daily limit"
        case let n? where n > 0: n.isMultiple(of: 60) ? "\(n / 60)-hour limit" : "\(n)-min limit"
        default: "Usage limit"
        }
    }
    func elapsed(_ date:Date)->Double? {
        guard let reset,let minutes,minutes>0 else{return nil}
        return min(1,max(0,1-reset.timeIntervalSince(date)/(60*Double(minutes))))
    }
    func timeUntilReset(at date: Date) -> String? {
        guard let reset, reset > date else { return nil }
        let minutes = Int(reset.timeIntervalSince(date) / 60)
        let hours = minutes / 60
        if hours >= 24 { return "\(hours / 24)d \(hours % 24)h" }
        if hours > 0 { return "\(hours)h \(minutes % 60)m" }
        return minutes > 0 ? "\(minutes)m" : "<1m"
    }
    func countdown(_ date:Date)->String {
        guard reset != nil else{return "\(remaining)% remaining"}
        guard let time = timeUntilReset(at: date) else { return "Refreshing usage…" }
        return "\(remaining)% remaining, resets in \(time)"
    }
    static func parse(_ response:Dict)->[UsageWindow]{
        guard let limits=(response["rateLimitsByLimitId"] as? [String:Dict])?["codex"] ?? response["rateLimits"] as? Dict else{return []}
        return ["primary","secondary"].compactMap{key -> UsageWindow? in
            guard let w=limits[key] as? Dict,let used=w["usedPercent"] as? Int else{return nil}
            let name:String
            switch w["windowDurationMins"] as? Int {
            case 10080:name="Weekly"
            case 1440:name="Daily"
            case let n? where n>0:name=n%60==0 ? "\(n/60) hours":"\(n) min"
            default:name=key.capitalized
            }
            return UsageWindow(id:name,remaining:max(0,min(100,100-used)),reset:(w["resetsAt"] as? Double).map(Date.init(timeIntervalSince1970:)),minutes:w["windowDurationMins"] as? Int)
        }
    }
}
extension Feed {
    func readUsage()throws->([UsageWindow],Bool?) {
        if !process.isRunning {try start()}
        let r=try request("account/rateLimits/read",[:])
        return (UsageWindow.parse(r),r["ordinaryUsageAllowed"] as? Bool)
    }
}
