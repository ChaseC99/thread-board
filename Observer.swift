import Foundation
// Never return a decision, a message, or any of the input payload.
let data = FileHandle.standardInput.readDataToEndOfFile()
if let o = try? JSONSerialization.jsonObject(with:data) as? [String:Any],
   let id = o["session_id"] as? String, UUID(uuidString:id) != nil,
   let turn = o["turn_id"] as? String, UUID(uuidString:turn) != nil,
   let event = o["hook_event_name"] as? String,
   ["UserPromptSubmit","PermissionRequest","Stop","Interrupt","PreModelRequest"].contains(event),
   o["agent_id"] as? String == nil {
    let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Agent Desk/Events")
    try? FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
    let target = dir.appendingPathComponent(id.lowercased()+".json")
    var record:[String:Any] = ["event":event,"turn":turn,"time":Date().timeIntervalSince1970]
    // Several hooks can replace this file before the board's watcher reads it.
    if event != "UserPromptSubmit", let previous=try? Data(contentsOf:target),
       let last=try? JSONSerialization.jsonObject(with:previous) as? [String:Any],
       last["turn"] as? String == turn {
        let key=last["event"] as? String == "UserPromptSubmit" ? "time":"promptAt"
        record["promptAt"]=last[key] as? Double
    }
    try? JSONSerialization.data(withJSONObject:record).write(to:target,options:.atomic)
}
