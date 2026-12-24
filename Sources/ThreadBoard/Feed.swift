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
enum ChatApp: String {
    case codex = "Codex"
    case claude = "Claude"

    var linkBase: URL {
        URL(string: self == .claude ? "claude://claude.ai/epitaxy/" : "codex://threads/")!
    }
}

struct Entry:Identifiable,Codable,Equatable {
    var id:String, title:String, path:String, updated:Double
    var activity:Activity?
    var lastPromptAt:Double?
    var recency: Double { lastPromptAt ?? updated }
    // Live hooks and unconfirmed interruptions still need history reconciliation.
    func canReuseTurn(updated stamp: Double, recency sent: Double?) -> Bool {
        updated == stamp && (sent == nil || sent == lastPromptAt)
            && ["completed", "failed", "interrupted"].contains(activity?.event ?? "")
    }
    mutating func notePrompt(_ time:Double?) {
        if let time, time > (lastPromptAt ?? 0) {lastPromptAt=time}
    }
    func showCheck(at now:Double)->Bool {
        guard let a=activity, status(true,now) == .finished else{return false}
        return now >= a.time && now-a.time < 3600
    }
    private static let codexRoot = URL.documentsDirectory.appending(path:"Codex",directoryHint:.isDirectory).path + "/"
    var project:String? {
        guard !isClaudeChat else { return nil }
        // Codex gives chats outside projects a dated working directory.
        if path.hasPrefix(Self.codexRoot),
           path.dropFirst(Self.codexRoot.count).wholeMatch(of: #/[0-9]{4}-[0-9]{2}-[0-9]{2}/[^/]+/?/#) != nil {
            return nil
        }
        return URL(filePath:path,directoryHint:.isDirectory).lastPathComponent
    }
    // Keep the three ID spaces distinct even when the UUIDs coincide.
    static let chatPrefix = "claude-chat-"
    var isClaudeChat: Bool { id.hasPrefix(Self.chatPrefix) }
    var isClaudeCode: Bool { id.hasPrefix("local_") }
    var isClaude: Bool { isClaudeCode || isClaudeChat }
    var app: ChatApp { isClaude ? .claude : .codex }
    var url: URL {
        if isClaudeChat {
            return URL(string: "claude://claude.ai/chat/")!.appendingPathComponent(String(id.dropFirst(Self.chatPrefix.count)))
        }
        return app.linkBase.appendingPathComponent(id)
    }
    func status(_ online:Bool, _ now:Double, pending:PendingRequests?=nil)->Phase {
        guard online, let a=activity else {return .unknown}
        switch a.event {
        case "Stop","completed":return .finished
        case "failed","interrupted","Interrupt":return .stopped
        case "UserPromptSubmit","PreModelRequest","inProgress","PermissionRequest":
            guard now-a.time < (a.approvalAt == nil ? 900 : 300) else {return .unknown}
            if let pending, pending.turn == a.turn {
                if pending.question {return .input}
                if let ready=pending.reviewAt, now >= ready {return .attention}
            }
            if let ready=a.approvalAt, now >= ready {return .attention}
            return .running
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
    case input,attention,running,finished,stopped,unknown,untracked
    var isActive:Bool {self == .input || self == .attention || self == .running}
    var label:String {["Needs input","Review request","Running","Finished","Stopped","Unknown",""][rawValue]}
}

enum Failure: Error { case offline, unsupported, methodUnavailable }
final class Feed {
    let process=Process(), input=Pipe(), output=Pipe()
    private var buffer=Data(), serial=0
    private func start() throws {
        guard process.executableURL == nil else { throw Failure.offline }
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
    private func send(_ obj:Dict)throws {
        var data=try JSONSerialization.data(withJSONObject:obj);data.append(10)
        try input.fileHandleForWriting.write(contentsOf:data)
    }
    private func response(_ method:String,_ params:Dict)throws->Data {
        guard process.isRunning else { throw Failure.offline }
        struct ResponseID:Decodable {let id:Int}
        serial+=1
        let timeout=DispatchWorkItem { [weak self] in if let p=self?.process,p.isRunning {p.terminate()} }
        DispatchQueue.global().asyncAfter(deadline:.now()+12,execute:timeout)
        defer {timeout.cancel()}
        try send(["id":serial,"method":method,"params":params])
        var start = buffer.startIndex
        while true {
            guard let i = buffer[start...].firstIndex(of: 10) else {
                let chunk = output.fileHandleForReading.availableData
                guard !chunk.isEmpty, buffer.count < 32_000_000 else { throw Failure.offline }
                start = buffer.endIndex
                buffer.append(chunk)
                continue
            }
            let line=buffer.prefix(upTo:i);buffer.removeSubrange(...i)
            start = buffer.startIndex
            guard (try? JSONDecoder().decode(ResponseID.self,from:line))?.id == serial else {continue}
            return line
        }
    }
    private func request(_ method:String,_ params:Dict)throws->Dict {
        let line=try response(method,params)
        guard let o=try JSONSerialization.jsonObject(with:line) as? Dict,
              let result=o["result"] as? Dict else {throw Failure.unsupported}
        return result
    }

    private struct Reply<T: Decodable>: Decodable {
        struct Error: Decodable { let code: Int }
        let result: T?
        let error: Error?
    }
    func read<T: Decodable>(_ method: String, _ params: Dict) throws -> T {
        let reply = try JSONDecoder().decode(Reply<T>.self, from: response(method, params))
        if reply.error?.code == -32601 { throw Failure.methodUnavailable }
        guard let result = reply.result else { throw Failure.unsupported }
        return result
    }

    // Only threads returned by this account's history, never the persisted board.
    // Keep the metadata needed by the cards and discard the raw rows immediately.
    private var cache = [String: (entry: Entry, file: URL?, forked: Bool)]()
    var sessionFiles: [String: URL] { cache.compactMapValues(\.file) }
    var recent: ArraySlice<(entry: Entry, file: URL?, forked: Bool)> {
        cache.values.sorted { $0.entry.recency > $1.entry.recency }.prefix(30)
    }
    var messageCache = [String:DailyMessages]()
    private func threads(_ limit:Int,ids:[String])throws->[Dict] {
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
    func load(_ limit: Int, ids: [String] = [], saved: [String:Entry] = [:]) throws -> [Entry] {
        if !process.isRunning {try start()}
        let rows=try threads(limit,ids:ids)
        var entries=[Entry]()
        if ids.isEmpty { cache.removeAll(keepingCapacity: true) }
        else { for id in ids { cache[id] = nil } }
        for row in rows {
            guard let id=row["id"] as? String,UUID(uuidString:id) != nil,let path=row["cwd"] as? String,let stamp=row["updatedAt"] as? Double else {continue}
            let title=(row["name"] as? String)?.trimmingCharacters(in:.whitespacesAndNewlines)
            let short=String((title ?? "").prefix(100)).components(separatedBy:"\n")[0]
            var e=Entry(id:id,title:short.isEmpty ? "Chat · "+id.suffix(6) : short,path:path,updated:stamp)
            // Recency includes follow-up messages sent during the same turn.
            e.lastPromptAt=row["recencyAt"] as? Double
            if let old = saved[id], old.canReuseTurn(updated: stamp, recency: e.lastPromptAt) {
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
            let file = (row["path"] as? String).map { URL(fileURLWithPath: $0) }
            cache[id] = (e, file, row["forkedFromId"] is String)
            entries.append(e)
        }
        return entries
    }

    func trustedHooks() -> Int {
        guard let result = try? request("hooks/list", ["cwds": []]), let rows = result["data"] as? [Dict],
              let hooks = rows.first?["hooks"] as? [Dict] else { return -1 }
        return hooks.filter {
            ($0["command"] as? String)?.contains("Agent Desk.app/Contents/MacOS/Observe") == true
                && $0["trustStatus"] as? String == "trusted" && $0["enabled"] as? Bool == true
        }.count
    }
}

struct UsageWindow: Equatable {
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
    static func parse(_ response: Dict) -> UsageWindow? {
        let limits = (response["rateLimitsByLimitId"] as? [String:Dict])?["codex"] ?? response["rateLimits"] as? Dict
        let windows = ["primary", "secondary"].compactMap { key -> UsageWindow? in
            guard let w = limits?[key] as? Dict, let used = w["usedPercent"] as? Int else { return nil }
            return UsageWindow(remaining: max(0, min(100, 100 - used)),
                               reset: (w["resetsAt"] as? Double).map(Date.init(timeIntervalSince1970:)),
                               minutes: w["windowDurationMins"] as? Int)
        }
        return windows.first { $0.minutes == 10080 } ?? windows.first
    }
}
extension Feed {
    func readUsage() throws -> (UsageWindow?, Bool?) {
        let r = try request("account/rateLimits/read", [:])
        return (UsageWindow.parse(r), r["ordinaryUsageAllowed"] as? Bool)
    }
}
