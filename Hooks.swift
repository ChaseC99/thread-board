import SwiftUI
enum Hooks {
    static let path=home.appendingPathComponent(".codex/hooks.json")
    static let command="'"+home.appendingPathComponent("Applications/Agent Desk.app/Contents/MacOS/Observe").path+"'"
    static let names=["UserPromptSubmit","PermissionRequest","PreModelRequest","Stop","Interrupt"]
    static func definition()throws->Data {
        let rows=Dictionary(uniqueKeysWithValues:names.map{($0,[["hooks":[["type":"command","command":command,"timeout":2] as Dict]]])})
        return try JSONSerialization.data(withJSONObject:["hooks":rows],options:[.sortedKeys,.prettyPrinted,.withoutEscapingSlashes])
    }
    static var installed:Bool {
        guard let current=try? Data(contentsOf:path),let expected=try? definition() else{return false}
        return current==expected
    }
    static func setup()throws{
        try definition().write(to:path,options:.withoutOverwriting)
    }
}
struct HookSetup:View {
    @ObservedObject var d:Desk
    @State var confirm=false
    var body:some View {
        let installed=Hooks.installed
        LabeledContent("Live activity"){
            Button(installed ? "Remove Hooks…":"Set Up Hooks…"){confirm=true}
                .confirmationDialog(installed ? "Remove the Thread Board hook definitions? History refresh will continue.":"Add five local hooks to ~/.codex/hooks.json?",isPresented:$confirm){
                    Button(installed ? "Remove Hooks":"Add Hooks"){
                        do {
                            if installed {
                                guard Hooks.installed else{return}
                                try FileManager.default.removeItem(at:Hooks.path)
                            } else {
                                guard !FileManager.default.fileExists(atPath:Hooks.path.path) else {d.error="Existing hooks.json preserved. Review it before adding hooks.";return}
                                try Hooks.setup()
                            }
                            d.trusted = -1;d.refresh(true)
                        } catch{d.error=error.localizedDescription}
                    }
                } message:{Text("Thread Board stores the latest event, its time, the turn ID and the last prompt time per chat. Codex requires your review before hooks run.")}
        }
    }
}
