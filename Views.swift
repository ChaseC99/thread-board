import SwiftUI
import UniformTypeIdentifiers
import ServiceManagement
struct TaskDrop:DropDelegate {
    // Only the matching section should highlight. Keep plain text for sidebar moves.
    static let current=UTType(exportedAs:"local.agentdesk.mac.current-threads")
    static let restorable=UTType(exportedAs:"local.agentdesk.mac.restorable-threads")
    static func provider(_ ids:Set<String>,archived:Bool,desk:Desk)->NSItemProvider {
        let text=ids.joined(separator:",")
        let provider=NSItemProvider(object:text as NSString)
        let time=Date().timeIntervalSince1970
        if !archived || ids.contains(where:{desk.canDragBack($0,at:time)}) {
            let type=archived ? restorable:current
            provider.registerDataRepresentation(forTypeIdentifier:type.identifier,visibility:.ownProcess){complete in
                complete(Data(text.utf8),nil)
                return nil
            }
        }
        return provider
    }
    var targeted:Binding<Bool>?
    let perform:(Set<String>)->Void
    func dropEntered(info:DropInfo){targeted?.wrappedValue=true}
    func dropExited(info:DropInfo){targeted?.wrappedValue=false}
    func performDrop(info:DropInfo)->Bool {
        targeted?.wrappedValue=false
        return load(info.itemProviders(for:[.plainText,Self.current,Self.restorable]))
    }
    func load(_ providers:[NSItemProvider])->Bool {
        for provider in providers {
            provider.loadObject(ofClass:NSString.self){value,_ in
                guard let text=value as? String else{return}
                let keys=Set(text.components(separatedBy:","))
                DispatchQueue.main.async{perform(keys)}
            }
        }
        return !providers.isEmpty
    }
    func dropUpdated(info:DropInfo)->DropProposal?{DropProposal(operation:.move)}
}

import UserNotifications

private struct RunningSpinner: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // A row can return to Running without getting a new identity.
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { context in
            let turns = context.date.timeIntervalSinceReferenceDate / 1.3
            Circle()
                .trim(from: 0, to: 0.7)
                .stroke(.secondary, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                .rotationEffect(.degrees(reduceMotion ? 0 : 360 * turns.truncatingRemainder(dividingBy: 1)))
        }
        .frame(width: 12, height: 12)
    }
}

struct Badge:View {
    let phase:Phase
    var check:Checkmark = .hidden
    private var label: String {
        guard phase == .finished else {return phase.label}
        switch check {
        case .opened: return "Finished, opened"
        case .unopened: return "Finished, unopened"
        case .hidden: return phase.label
        }
    }
    var body:some View {
        Group {
            switch phase {
            case .running: RunningSpinner()
            case .input, .attention:
                Image(systemName:"hand.raised")
                    .font(.system(size:14,weight:.medium))
                    .foregroundStyle(.blue)
            case .finished:
                if check != .hidden {
                    Image(systemName:"checkmark").fontWeight(.bold)
                        .foregroundStyle(check == .opened ? Color.secondary : Color.green)
                } else {Color.clear}
            case .stopped:Image(systemName:"stop.circle").foregroundStyle(.secondary)
            case .unknown:Image(systemName:"questionmark.circle").foregroundStyle(.secondary)
            }
        }.frame(width:18,height:18).accessibilityLabel(label).help(phase == .attention ? "Open Codex to review a possible approval request.":label)
    }
}
struct Actions:View {
    @ObservedObject var d:Desk
    let e:Entry
    let archived:Bool
    var compact=false
    var body:some View {
        if archived {Button("Restore",systemImage:"arrow.uturn.backward"){d.restore([e.id])}}
        else {Button("Archive",systemImage:"archivebox"){d.archive([e.id])}}
        Button("Open in Codex",systemImage:"arrow.up.right"){d.open(e)}
        Button("Copy Chat Link",systemImage:"link"){d.copy(e)}
        if !compact {
            Divider()
            Button("Rename Locally…"){d.alias(e)}
            Menu("Move to"){
                Button("Ungrouped"){d.move([e.id],nil)}
                ForEach(d.data.groups){g in Button(g.name){d.move([e.id],g.id)}}
                Button("New Group…"){d.group([e.id])}
            }
        }
    }
}
private struct TaskScrollView<Content:View>:View {
    var newestLast = false
    @ViewBuilder let content:()->Content
    var body:some View {
        GeometryReader{viewport in
            ScrollView {
                // Older fills the spare space on the history side of the list.
                VStack(spacing:0){content()}
                    .frame(minHeight:viewport.size.height,alignment:newestLast ? .bottom : .top)
            }
            .defaultScrollAnchor(newestLast ? .bottom : nil)
        }
    }
}
private struct DropOutline:View {
    let targeted:Bool
    let compact:Bool
    let inset:CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body:some View {
        RoundedRectangle(cornerRadius:compact ? 7:10,style:.continuous)
            .strokeBorder(Color.primary.opacity(0.38),lineWidth:1.5)
            .padding(.horizontal,inset/2).padding(.vertical,1)
            .opacity(targeted ? 1:0)
            .animation(reduceMotion ? nil : .easeOut(duration:0.12),value:targeted)
            .allowsHitTesting(false)
    }
}
private struct RecentSection<Content:View>:View {
    let enabled:Bool
    let empty:Bool
    let compact:Bool
    var inset:CGFloat=0
    let restore:(Set<String>)->Void
    @ViewBuilder let content:()->Content
    @State private var targeted=false
    var body:some View {
        VStack(spacing:0){
            if empty && enabled {
                Label("Drop here to restore",systemImage:"arrow.uturn.backward")
                    .font(.callout).foregroundStyle(.secondary)
                    .frame(height:compact ? 28:40)
            } else {content()}
        }
        .frame(maxWidth:.infinity)
        .contentShape(Rectangle())
        .overlay{DropOutline(targeted:targeted,compact:compact,inset:inset)}
        .onDrop(of:enabled ? [TaskDrop.restorable]:[],delegate:TaskDrop(targeted:$targeted,perform:restore))
    }
}
private enum BoardAnchor { case older, recent }

private struct OlderSection<Content:View>:View {
    let count:Int
    @Binding var expanded:Bool
    let compact:Bool
    var inset:CGFloat=0
    var aboveRecent = false
    let archive:(Set<String>)->Void
    @ViewBuilder let content:()->Content
    @State private var targeted=false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var spacing:CGFloat {compact ? 0:1}
    @ViewBuilder private var rows:some View {
        if expanded && count > 0 {LazyVStack(spacing:spacing){content()}}
    }
    var body:some View {
        let direction = aboveRecent ? "chevron.up" : "chevron.down"
        // Keep the button out of the lazy stack's first estimate of the row heights.
        VStack(spacing:spacing){
            if aboveRecent {rows}
            Button{expanded.toggle()}label:{
                HStack(spacing:6){
                    Image(systemName:targeted ? "archivebox.fill" : (expanded ? direction : "chevron.right"))
                        .font(.caption.bold()).frame(width:12).accessibilityHidden(true)
                    Text("Older").fontWeight(.semibold)
                    Text("\(count)").monospacedDigit().foregroundStyle(.secondary)
                    Capsule().fill(Color.secondary.opacity(targeted ? 0.65:0.20)).frame(height:targeted ? 2:1)
                }.font(.callout).foregroundStyle(targeted ? Color.primary:Color.secondary)
                    .padding(.horizontal,9).frame(height:compact ? 28:34).contentShape(Rectangle())
                    .animation(reduceMotion ? nil : .easeOut(duration:0.12),value:targeted)
            }.buttonStyle(.plain)
                .help(aboveRecent ? "Archived threads and chats inactive for an hour. Drop here or above to archive." : "Archived threads and chats inactive for an hour. Drop here or below to archive.")
                .accessibilityHint(aboveRecent ? "Drop here or above to archive threads." : "Drop here or below to archive threads.")
                .id(BoardAnchor.older)
            if !aboveRecent {rows}
        }
        .padding(.horizontal,inset).padding(aboveRecent ? .top : .bottom,compact ? 0:6)
        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:aboveRecent ? .bottom : .top)
        .contentShape(Rectangle())
        .overlay{DropOutline(targeted:targeted,compact:compact,inset:inset)}
        .onDrop(of:[TaskDrop.current],delegate:TaskDrop(targeted:$targeted,perform:archive))
    }
}
private struct ChatRowHighlight: ViewModifier {
    let current: Bool
    let hovered: Bool
    var selected = false
    var compact = false

    private var fill: Color {
        if selected { return .accentColor.opacity(0.21) }
        if current { return .primary.opacity(hovered ? 0.12 : 0.08) }
        guard hovered else { return .clear }
        return compact ? .accentColor.opacity(0.14) : .primary.opacity(0.05)
    }

    func body(content: Content) -> some View {
        content
            .background(fill, in: RoundedRectangle(cornerRadius: compact ? 7 : 8))
            .accessibilityValue(current ? Text("Current chat") : Text(""))
    }
}

private struct MenuBlocks:View {
    @ObservedObject var d:Desk
    let blocks:[TaskBlock]
    @Binding var flipped:Set<String>
    let close:()->Void
    @State private var hover:String?
    func expanded(_ id:String)->Bool {d.data.expand != flipped.contains(id)}
    var body:some View {
        ForEach(blocks){b in
            VStack(spacing:0){
                if let g=b.group {
                    Button {
                        if !flipped.insert(b.id).inserted {flipped.remove(b.id)}
                    } label:{
                        HStack(spacing:5){
                            Image(systemName:expanded(b.id) ? "chevron.down":"chevron.right").font(.caption.bold()).foregroundStyle(.secondary).frame(width:13)
                            Text(g.name).bold()
                            Spacer();if !expanded(b.id) {Badge(phase:d.summary(b),check:d.checkmark(b))}
                            Text("(\(b.items.count))").foregroundStyle(.secondary)
                        }.padding(.horizontal,7).frame(height:26).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                if b.group == nil || expanded(b.id) {
                    ForEach(b.items){e in
                        Button {close();d.open(e)} label:{
                            HStack{
                                Text(d.title(e)).fontWeight(b.group == nil ? .semibold:.regular)
                                Spacer(minLength:4);Badge(phase:d.phase(e),check:d.checkmark(e))
                            }.padding(.leading,b.group == nil ? 10:26).padding(.trailing,7).frame(height:26)
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                            .modifier(ChatRowHighlight(current:d.isCurrent(e),hovered:hover==e.id,compact:true))
                            .onHover{hover=$0 ? e.id:nil}
                            .help([d.title(e),d.project(e)].compactMap{$0}.joined(separator:" · "))
                            .onDrag{TaskDrop.provider([e.id],archived:b.archived,desk:d)}
                            .contextMenu{Actions(d:d,e:e,archived:b.archived,compact:true)}
                    }
                }
                if b.id != blocks.last?.id {Divider().frame(height:7)}
            }
        }
    }
}
struct Compact:View {
    @State private var showOlder=false
    @ObservedObject var d:Desk
    @State var flipped=Set<String>()
    let resize:(CGFloat)->Void
    let close:()->Void
    func expanded(_ id:String)->Bool {d.data.expand != flipped.contains(id)}
    var body:some View {
        let blocks=d.blocks(menu:true)
        let current=blocks.filter{!$0.archived}
        let older=blocks.filter(\.archived)
        let olderCount=older.reduce(0){$0+$1.items.count}
        let canRestore=showOlder && older.contains{block in block.items.contains{d.canDragBack($0.id,at:d.now)}}
        let visible=showOlder ? blocks:current
        let count=visible.reduce(0){$0+($1.group == nil ? 1:1+(expanded($1.id) ? $1.items.count:0))}
        let dividers=max(0,current.count-1)+(showOlder ? max(0,older.count-1):0)
        let ideal=CGFloat(blocks.isEmpty ? 26:count*26+dividers*7+28)+(d.online ? 50:73)+(current.isEmpty && canRestore ? 28:0)
        VStack(spacing:4){
            if !d.online {Text("History unavailable · showing saved tasks").font(.caption).foregroundStyle(.secondary)}
            if blocks.isEmpty {Text("No open tasks").foregroundStyle(.secondary).frame(maxHeight:.infinity)}
            else {
                TaskScrollView {
                    RecentSection(enabled:canRestore,empty:current.isEmpty,compact:true,restore:{d.dragBack($0)}){
                        MenuBlocks(d:d,blocks:current,flipped:$flipped,close:close)
                    }
                    OlderSection(count:olderCount,expanded:$showOlder,compact:true,archive:d.archive){
                        MenuBlocks(d:d,blocks:older,flipped:$flipped,close:close)
                    }
                }.lineLimit(1).scrollBounceBehavior(.basedOnSize)
            }
            Divider()
            Button{close();d.openWindow?()}label:{HStack{Label("Open Thread Board",systemImage:"macwindow");Spacer();Image(systemName:"arrow.up.forward")}.font(.callout).foregroundStyle(.secondary).padding(.horizontal,9).frame(height:24).contentShape(Rectangle())}.buttonStyle(.plain)
        }.padding(8).frame(maxWidth:.infinity,maxHeight:.infinity)
        .background(.regularMaterial,in:RoundedRectangle(cornerRadius:15))
        .overlay(RoundedRectangle(cornerRadius:15).strokeBorder(.primary.opacity(0.13)))
        .onChange(of:ideal,initial:true){DispatchQueue.main.async{resize(ideal)}}
    }
}
struct SettingsPane:View {
    var narrow:Bool
    @ObservedObject var d:Desk
    @State var login=SMAppService.mainApp.status == .enabled
    var body:some View {
        Form {
            Section("General"){
                Toggle("Launch at login",isOn:$login).onChange(of:login){
                    do{if login {try SMAppService.mainApp.register()}else{try SMAppService.mainApp.unregister()}}
                    catch{d.error=error.localizedDescription}
                    if SMAppService.mainApp.status == .requiresApproval {SMAppService.openSystemSettingsLoginItems()}
                    login=SMAppService.mainApp.status == .enabled
                }
                Toggle("Show in menu bar",isOn:$d.data.menu).onChange(of:d.data.menu){if !d.data.menu {d.data.dock=true};d.settingsChanged?()}
                Toggle("Show in Dock",isOn:$d.data.dock).disabled(!d.data.menu).onChange(of:d.data.dock){d.settingsChanged?()}
                Toggle("Expand groups by default",isOn:$d.data.expand)
                Toggle("Restore archived tasks on a new turn",isOn:$d.data.resurface)
                Toggle("Notify when approval is requested",isOn:$d.data.notify).onChange(of:d.data.notify){
                    if d.data.notify {UNUserNotificationCenter.current().requestAuthorization(options:[.alert,.sound]){ok,_ in if !ok {DispatchQueue.main.async{d.data.notify=false;d.error="Enable notifications in System Settings."}}}}
                }
            }
            Section("Codex"){
                LabeledContent("Local history",value:d.online ? "Connected":"Unavailable")
                HookSetup(d:d)
                LabeledContent("Trusted activity hooks",value:d.trusted<0 ? "Unknown":"\(d.trusted) of 5")
                Text("Review the five Thread Board hooks in Codex → Settings → Hooks. Approval alerts are hints. Long-running tasks without recent activity may show Unknown.").font(.callout).foregroundStyle(.secondary)
                Button("Import up to 100 recent chats"){d.limit=100;d.refresh(true)}
            }
            Section("Projects"){
                if !narrow {
                    HStack {
                        Text("Show project")
                        Spacer()
                        Text("Display name").frame(width:190,alignment:.leading)
                    }.font(.caption.weight(.medium)).foregroundStyle(.secondary)
                }
                ForEach(d.data.projectNames,id:\.self){p in
                    let layout=narrow ? AnyLayout(VStackLayout(alignment:.leading,spacing:6)):AnyLayout(HStackLayout(spacing:12))
                    layout{
                        Toggle(isOn:Binding(get:{!d.data.hidden.contains(p)},set:{if $0 {d.data.hidden.remove(p)}else{d.data.hidden.insert(p)}})){
                            Text(p).lineLimit(1).truncationMode(.middle)
                        }.toggleStyle(.checkbox).frame(maxWidth:.infinity,alignment:.leading).help(p)
                        TextField("",text:Binding(get:{d.data.projects[p] ?? ""},set:{d.data.projects[p]=$0.isEmpty ? nil:$0}),prompt:Text(narrow ? "Display name":p))
                            .labelsHidden().multilineTextAlignment(.leading).textFieldStyle(.roundedBorder)
                            .frame(width:narrow ? nil:190).frame(maxWidth:narrow ? .infinity:nil)
                            .accessibilityLabel("Display name for "+p)
                    }.padding(.vertical,2)
                }
            }
            Button("Quit Thread Board"){NSApp.terminate(nil)}
        }.formStyle(.grouped)
    }
}

private struct BarSymbol: View {
    let name: String

    var body: some View {
        Image(systemName: name)
            .font(.system(size: 16))
            .frame(width: 26, height: 26)
            .contentShape(Rectangle())
    }
}

private struct SettingsButton: View {
    @ObservedObject var d: Desk

    var body: some View {
        Button { d.selected = "settings" } label: {
            BarSymbol(name: "gearshape")
        }
        .buttonStyle(.plain).help("Settings (⌘,)").accessibilityLabel("Settings")
    }
}

private struct NewGroupButton: View {
    @ObservedObject var d: Desk

    var body: some View {
        Button { d.group(d.selection) } label: {
            BarSymbol(name: "folder.badge.plus")
        }
        .buttonStyle(.plain)
        .help(d.selection.isEmpty ? "New Group" : "Group selection (⌘G)")
        .accessibilityLabel(d.selection.isEmpty ? "New Group" : "Group selection")
    }
}

struct MainView:View {
    @ObservedObject var d:Desk
    @State private var flip=Set<String>()
    @State private var hover:String?
    @State private var anchor:String?
    @State private var showOlder=false
    @State private var atBottom=true
    @State private var carousel = Carousel()
    @FocusState private var searching:Bool
    var title:String {["all":"All Tasks","done":"Archive","loose":"Ungrouped","settings":"Settings"][d.selected] ?? d.data.groups.first{$0.id==d.selected}?.name ?? "Tasks"}
    func expanded(_ id:String)->Bool {d.data.expand != flip.contains(id)}
    func destination(_ name:String,_ symbol:String,_ key:String)->some View {
        let active=key=="loose" || key=="done" || d.data.groups.contains(where:{$0.id==key})
        return Button{d.selected=key} label:{
            HStack(spacing:8){
                Image(systemName:symbol).frame(width:18).foregroundStyle(d.selected==key ? Color.accentColor:Color.secondary)
                Text(name).lineLimit(1)
                Spacer(minLength:0)
            }.padding(.horizontal,9).frame(height:31).background(d.selected==key ? Color.accentColor.opacity(0.15):.clear,in:RoundedRectangle(cornerRadius:8)).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(d.selected==key ? .isSelected:[])
        .onDrop(of:active ? [UTType.plainText]:[],delegate:TaskDrop{ids in
            if key=="done" {d.archive(ids)} else {d.move(ids,key=="loose" ? nil:key)}
        })
    }
    @ViewBuilder func groupActions(_ g:Folder)->some View {
        Button("Rename Group…"){if let n=d.edit("Rename Group",g.name),let i=d.data.groups.firstIndex(of:g){d.data.groups[i].name=n}}
        Button("Ungroup Tasks and Remove Group"){d.move(Set(d.data.membership.filter{$0.value==g.id}.keys),nil);d.data.groups.removeAll{$0.id==g.id};d.selected="all"}
    }
    var sidebar:some View {
        VStack(spacing:4){
            ScrollView {
                VStack(spacing:2){
                    destination("All Tasks","tray.full","all")
                    destination("Ungrouped","square.dashed","loose")
                    destination("Archive","archivebox","done")
                    HStack{
                        Text("Groups").font(.callout.weight(.semibold)).foregroundStyle(.secondary)
                        Spacer()
                        Button{d.group([])}label:{Image(systemName:"plus").fontWeight(.medium).frame(width:24,height:24).contentShape(Rectangle())}.buttonStyle(.plain).help("New Group").accessibilityLabel("New Group")
                    }.padding(.leading,10).padding(.trailing,4).padding(.top,15)
                    ForEach(d.data.groups){g in
                        destination(g.name,"folder",g.id).contextMenu{groupActions(g)}
                    }
                }
            }
            Divider()
            destination("Settings","gearshape","settings")
        }.padding(9).frame(width:192).background(.regularMaterial)
    }
    var picker:some View {
        Menu {
            Button("All Tasks",systemImage:"tray.full"){d.selected="all"}
            Button("Ungrouped",systemImage:"square.dashed"){d.selected="loose"}
            Button("Archive",systemImage:"archivebox"){d.selected="done"}
            Divider()
            ForEach(d.data.groups){g in Button(g.name,systemImage:"folder"){d.selected=g.id}}
            Button("New Group…",systemImage:"plus"){d.group([])}
        }label:{HStack(spacing:5){Text(title).font(.headline).lineLimit(1);Image(systemName:"chevron.down").font(.caption)}}
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize(horizontal:false,vertical:true)
    }
    var search:some View {
        HStack(spacing:6){
            Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
            TextField("Search",text:$d.query).textFieldStyle(.plain).focused($searching).onExitCommand{d.query="";searching=false}
            if !d.query.isEmpty {Button{d.query=""}label:{Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary)}.buttonStyle(.plain)}
        }.padding(.horizontal,8).frame(height:27).background(.primary.opacity(0.055),in:RoundedRectangle(cornerRadius:8))
        .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(searching ? Color.accentColor:.clear))
    }
    func header(_ small:Bool)->some View {
        VStack(spacing:7){
            HStack(spacing:10){
                if small {picker} else {Text(title).font(.title3.bold()).lineLimit(1)}
                Spacer(minLength:0)
                if d.selected != "settings" {
                    if !small {search.frame(maxWidth:216)}
                    if !d.selection.isEmpty {Text("\(d.selection.count) selected").font(.caption).foregroundStyle(.secondary)}
                    if small { SettingsButton(d: d) } else { NewGroupButton(d: d) }
                } else if small {Button("Done"){d.selected="all"}}
            }
            if small && d.selected != "settings"{search}
        }.padding(.horizontal,small ? 10:16).padding(.vertical,small ? 8:11)
    }
    func activate(_ e:Entry,small:Bool){
        let mods=NSEvent.modifierFlags
        if mods.contains(.shift),let a=anchor {
            let ids=d.blocks(newestLast:small).filter{showOlder || d.selected=="done" || !$0.archived}.flatMap{b in b.group==nil || expanded(b.id) ? b.items.map(\.id):[]}
            if let i=ids.firstIndex(of:a),let j=ids.firstIndex(of:e.id){d.selection=Set(ids[min(i,j)...max(i,j)]);return}
        }
        if mods.contains(.command) || mods.contains(.shift){
            if !d.selection.insert(e.id).inserted {d.selection.remove(e.id)}
            anchor=e.id
        } else {d.selection=[];anchor=nil;d.open(e)}
    }
    @ViewBuilder func actions(_ e:Entry,archived:Bool)->some View {
        if d.selection.count>1 && d.selection.contains(e.id){
            Button("Group Selection…"){d.group(d.selection)}
            Menu("Move Selected To"){
                Button("Ungrouped"){d.move(d.selection,nil)}
                ForEach(d.data.groups){g in Button(g.name){d.move(d.selection,g.id)}}
            }
            if archived {Button("Restore Selected"){d.restore(d.selection)}}
            else {Button("Archive Selected"){d.archive(d.archivableSelection)}}
        }else{Actions(d:d,e:e,archived:archived)}
    }
    func row(_ e:Entry,_ small:Bool,_ b:TaskBlock)->some View {
        let phase=d.phase(e)
        return HStack(spacing:0){
            Button{activate(e,small:small)}label:{
                HStack(spacing:small ? 7:11){
                    VStack(alignment:.leading,spacing:2){
                        Text(d.title(e)).font(.body.weight(.medium)).lineLimit(1).truncationMode(.tail)
                        if let project=d.project(e) {
                            Text(project).font(small ? .caption:.callout).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer(minLength:2)
                    if !small {Text(phase.label).foregroundStyle(.secondary).font(.callout).lineLimit(1).fixedSize()}
                    Badge(phase:phase,check:d.checkmark(e)).padding(.trailing,10)
                }.padding(.leading,(b.group != nil ? 16:0)+(small ? 6:10)).padding(.vertical,small ? 6:9)
                .frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .modifier(ChatRowHighlight(current:d.isCurrent(e),hovered:hover==e.id,selected:d.selection.contains(e.id)))
                .help(d.title(e)+" · "+phase.label+"\n"+e.path+"\nClick to open · ⌘-click to select")
        }
        .onHover{if $0{hover=e.id}else if hover==e.id{hover=nil}}
        .contentShape(Rectangle()).contextMenu{actions(e,archived:b.archived)}
        .onDrag {TaskDrop.provider(d.selection.contains(e.id) ? d.selection:[e.id],archived:b.archived,desk:d)}
    }
    func groupCard(_ b:TaskBlock,_ g:Folder,_ small:Bool)->some View {
        VStack(spacing:0){
            Button{if !flip.insert(b.id).inserted {flip.remove(b.id)}}label:{
                HStack(spacing:7){
                    Image(systemName:expanded(b.id) ? "chevron.down":"chevron.right").font(.caption.bold()).frame(width:10)
                    Image(systemName:"folder").foregroundStyle(.secondary)
                    Text(g.name).fontWeight(.semibold).lineLimit(1)
                    Spacer(minLength:0)
                    if !expanded(b.id) {Badge(phase:d.summary(b),check:d.checkmark(b))}
                    Text("\(b.items.count)").font(.caption.bold()).foregroundStyle(.secondary).padding(.horizontal,6).padding(.vertical,2).background(.primary.opacity(0.08),in:Capsule())
                }.padding(.horizontal,10).frame(height:small ? 32:36).background(Color.primary.opacity(0.035)).contentShape(Rectangle())
            }.buttonStyle(.plain).contextMenu{groupActions(g)}
            if expanded(b.id){
                ForEach(b.items){e in
                    if e.id != b.items.first?.id {Divider().padding(.leading,small ? 22:26)}
                    row(e,small,b)
                }
            }
        }.background(Color.primary.opacity(0.018)).clipShape(RoundedRectangle(cornerRadius:11))
        .overlay(RoundedRectangle(cornerRadius:11).strokeBorder(Color.primary.opacity(0.10)))
        .padding(.vertical,5).onDrop(of:b.archived ? []:[TaskDrop.current],delegate:TaskDrop{d.move($0,g.id)})
    }
    @ViewBuilder func taskBlock(_ b:TaskBlock,_ small:Bool)->some View {
        if let g=b.group {groupCard(b,g,small)}
        else if let e=b.items.first {row(e,small,b)}
    }
    func tasks(_ small:Bool)->some View {
        let blocks=d.blocks(newestLast:small)
        let current=d.selected=="done" ? blocks:blocks.filter{!$0.archived}
        let aged=blocks.filter(\.archived)
        let olderCount=aged.reduce(0){$0+$1.items.count}
        let canRestore=d.selected != "done" && showOlder && aged.contains{block in block.items.contains{d.canDragBack($0.id,at:d.now)}}
        let inset:CGFloat=small ? 6:12
        let showHistory = d.selected != "done" && !blocks.isEmpty
        let history = OlderSection(count:olderCount,expanded:$showOlder,compact:false,inset:inset,aboveRecent:small,archive:d.archive){
            ForEach(aged){b in taskBlock(b,small)}
        }
        return VStack(spacing:0){
            ScrollViewReader { proxy in
                TaskScrollView(newestLast:small) {
                    if small && showHistory {
                        history.overlay {
                            if !showOlder && d.boardVisible {
                                // The collapsed header flexes to fill unused space.
                                // Its overlay never pushes a recent row offscreen.
                                BoardExtras(d: d, carousel: $carousel).padding(.bottom, 40)
                            }
                        }
                    }
                    RecentSection(enabled:canRestore,empty:current.isEmpty,compact:false,inset:inset,restore:{d.dragBack($0)}){
                        LazyVStack(spacing:1){
                            ForEach(current){b in taskBlock(b,small)}
                        }
                        .padding(.horizontal,inset)
                        .padding(.top,small && showHistory ? 0:6)
                        .padding(.bottom,!small && showHistory ? 0:6)
                    }
                    .id(BoardAnchor.recent)
                    .onGeometryChange(for:Bool.self) { recent in
                        guard small, let viewport=recent.bounds(of:.scrollView) else {return true}
                        return recent.size.height <= viewport.maxY + 1
                    } action: { atBottom=$0 }
                    if !small && showHistory { history }
                }
                .id(small)
                .onChange(of:showOlder) {
                    // Leave the bottom anchor alone unless the user scrolled up to reach Older.
                    if small && showOlder && showHistory && !atBottom && d.query.isEmpty {
                        proxy.scrollTo(BoardAnchor.older,anchor:UnitPoint(x:0.5,y:0.25))
                    }
                }
                .onChange(of:current.last?.items.last?.lastPromptAt) { previous, latest in
                    guard small, showHistory, !showOlder, d.query.isEmpty,
                          (latest ?? 0) > (previous ?? 0) else {return}
                    proxy.scrollTo(BoardAnchor.recent,anchor:.bottom)
                }
            }.id(d.selected)
            .overlay {
                if blocks.isEmpty {
                    VStack(spacing: 0) {
                        if small && d.boardVisible && !showOlder && d.selected != "done" && d.query.isEmpty {
                            BoardExtras(d: d, carousel: $carousel)
                        }
                        ContentUnavailableView(d.query.isEmpty ? "No tasks":"No matches",systemImage:"tray")
                            .frame(maxHeight: small && !showOlder && d.selected != "done" ? 145 : .infinity)
                    }
                }
            }
            Divider()
            HStack(spacing:5) {
                if small { UsageButton(d:d, leading:true) }
                Button{d.manualRefresh()}label:{
                        ZStack{
                            if d.checking {ProgressView().controlSize(.small)}
                            else {Image(systemName:"arrow.clockwise")}
                        }.frame(width:22,height:22).contentShape(Rectangle())
                    }.buttonStyle(.plain).keyboardShortcut("r").help("Recheck recent local chats and latest turns").accessibilityLabel("Refresh history").disabled(d.checking)
                Text(!d.result.isEmpty ? d.result : d.online ? (d.last?.formatted(date:.omitted,time:.shortened) ?? ""):"History unavailable").lineLimit(1).help("Last successful history refresh")
                Spacer(minLength:2)
                if d.trusted<5 {Button("Hooks"){d.selected="settings"}.buttonStyle(.link)}
                if !small {Text("\(blocks.reduce(0){$0+$1.items.count}) tasks").lineLimit(1)}
                if small { NewGroupButton(d: d).foregroundStyle(.primary) } else { UsageButton(d:d) }
            }.font(.caption).foregroundStyle(.secondary).padding(.horizontal,11).padding(.vertical,5).zIndex(1)
        }
    }
    var body:some View {
        GeometryReader{geo in
            let small=geo.size.width<650
            HStack(spacing:0){
                if !small {sidebar;Divider()}
                VStack(spacing:0){
                    header(small)
                    Divider()
                    if !d.error.isEmpty {HStack{Text(d.error);Spacer();Button("Dismiss"){d.error=""}}.padding(9)}
                    if d.selected=="settings"{SettingsPane(narrow:geo.size.width<480,d:d)}
                    else {tasks(small)}
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            }
        }.frame(minWidth:280,minHeight:320)
        .onChange(of:d.selected){d.selection=[];anchor=nil;d.query="";showOlder=false}
        .onChange(of:d.query){d.selection=[];anchor=nil;showOlder = !d.query.isEmpty}
        .onChange(of:showOlder){d.selection=[];anchor=nil}
        .background(Button("Find"){searching=true}.keyboardShortcut("f").hidden())
    }
}




struct UsageButton:View {
    @ObservedObject var d:Desk
    var leading=false
    @State private var hover=false
    @State private var pinned=false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var window:UsageWindow? {d.usage.first(where:{$0.minutes==10080}) ?? d.usage.first}
    var body:some View {
        TimelineView(.periodic(from:.now,by:60)){context in
            let date=context.date
            Button {
                d.checkUsage()
                pinned.toggle()
            } label:{
                ZStack {
                    Circle().stroke(Color.secondary.opacity(0.32),lineWidth:2.2)
                    if let w=window, w.reset.map({$0>date}) ?? true {
                        Circle().trim(from:0,to:CGFloat(w.remaining)/100)
                            .stroke(Color.primary.opacity(0.84),style:StrokeStyle(lineWidth:2.2,lineCap:.round))
                            .rotationEffect(.degrees(-90))
                        if let elapsed=w.elapsed(date) {
                            Capsule().fill(Color(nsColor:.windowBackgroundColor)).frame(width:3.5,height:7)
                                .overlay(Capsule().fill(Color.primary.opacity(0.72)).frame(width:1.5,height:6))
                                .offset(y:-10).rotationEffect(.degrees(-360*elapsed))
                        }
                    }
                }.frame(width:20,height:20).padding(5).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("Codex Usage")
            .accessibilityValue(window?.countdown(date) ?? "Unavailable")
            .onAppear{d.checkUsage()}
            .onChange(of:date){ if let reset=window?.reset,reset<=date {d.checkUsage()} }
            .onHover{over in
                hover=over
                if over {d.checkUsage()}
            }
            .overlay(alignment:leading ? .bottomLeading : .bottomTrailing){
                if hover || pinned {
                    UsageDetail(window: window, date: date, full: pinned, busy: d.usageBusy, allowed: d.usageAllowed)
                        .offset(y:-34)
                        .allowsHitTesting(pinned)
                        .transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration:0.12),value:hover || pinned)
            .background {
                if pinned { UsageDismissal { pinned=false; hover=false } }
            }
            .onReceive(NotificationCenter.default.publisher(for:NSApplication.didResignActiveNotification)){_ in
                pinned=false
                hover=false
            }
        }
    }
}

// Observe only this app while expanded. Let clicks outside continue to their target.
private struct UsageDismissal:NSViewRepresentable {
    let dismiss:()->Void
    class Anchor:NSView {
        var monitor:Any?
        override func hitTest(_ point:NSPoint)->NSView? { nil }
    }
    func makeNSView(context:Context)->Anchor {
        let anchor=Anchor()
        anchor.monitor=NSEvent.addLocalMonitorForEvents(matching:[.leftMouseDown,.rightMouseDown,.keyDown]){ [weak anchor] event in
            guard let anchor else {return event}
            if event.type == .keyDown {
                if event.keyCode == 53 {dismiss();return nil}
            } else if event.window !== anchor.window || !anchor.bounds.contains(anchor.convert(event.locationInWindow,from:nil)) {
                dismiss()
            }
            return event
        }
        return anchor
    }
    func updateNSView(_ view:Anchor,context:Context) {}
    static func dismantleNSView(_ view:Anchor,coordinator:()) {
        if let monitor=view.monitor {NSEvent.removeMonitor(monitor)}
        view.monitor=nil
    }
}

private struct UsageDetail: View {
    let window: UsageWindow?
    let date: Date
    let full: Bool
    let busy: Bool
    let allowed: Bool?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // The percentage leads on expansion. Let the countdown slide clear before collapsing.
    private var panelAnimation: Animation? {
        guard !reduceMotion else { return nil }
        let spring = Animation.spring(duration: 0.28, bounce: 0.22)
        return full ? spring : spring.delay(0.05)
    }

    private var countdownAnimation: Animation? {
        guard !reduceMotion else { return nil }
        let spring = Animation.snappy(duration: 0.24)
        return full ? spring.delay(0.04) : spring
    }

    private var labelTransition: AnyTransition {
        reduceMotion ? .identity : .asymmetric(
            insertion: .opacity.animation(.easeOut(duration: 0.08).delay(0.16)),
            removal: .opacity.animation(.easeOut(duration: 0.04))
        )
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: full ? 11 : 10)
        let layout = full
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 0))
        VStack(alignment: .leading, spacing: 10) {
            if let window, window.reset.map({ $0 > date }) ?? true {
                let time = window.timeUntilReset(at: date)
                layout {
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        Text("\(window.remaining)%")
                            .font(.system(size: full ? 18 : 12, weight: full ? .semibold : .bold))
                            .monospacedDigit()
                        Text("remaining")
                            .font(.system(size: full ? 13 : 12, weight: .medium))
                            .padding(.leading, full ? 5 : 3)
                        if full {
                            Spacer(minLength: 4)
                            Text(window.limitLabel).opacity(0.7).transition(labelTransition)
                        }
                    }
                    .geometryGroup()
                    if full {
                        UsageBar(remaining: window.remaining).transition(labelTransition)
                    } else if time != nil {
                        Text("·").bold().opacity(0.46).padding(.horizontal, 6)
                            .accessibilityHidden(true).transition(labelTransition)
                    }
                    if let reset = window.reset, let time {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text("Resets in \(time)")
                                .monospacedDigit().fontWeight(full ? .medium : .regular)
                                .opacity(full ? 1 : 0.72)
                                .geometryGroup()
                                .animation(countdownAnimation, value: full)
                            if full {
                                Spacer(minLength: 0)
                                Text("\(reset, format: .dateTime.month(.abbreviated).day()), \(reset, format: .dateTime.hour().minute())")
                                    .opacity(0.7).transition(labelTransition)
                            }
                        }
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            } else if window != nil {
                Text("Refreshing usage…")
            } else {
                Text(busy ? "Checking usage…" : "Usage unavailable")
            }
            if full && allowed == false {
                Text("Included usage is unavailable.").foregroundStyle(.orange).transition(labelTransition)
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(Color(nsColor: .labelColor))
        .padding(.horizontal, 12)
        .padding(.vertical, full ? 11 : 7)
        .frame(width: full ? 252 : nil, alignment: .leading)
        .fixedSize()
        .background(.regularMaterial, in: shape)
        .clipShape(shape)
        .overlay(shape.strokeBorder(.primary.opacity(0.12)))
        .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
        .animation(panelAnimation, value: full)
    }
}

private struct UsageBar: View {
    let remaining: Int

    var body: some View {
        GeometryReader { geometry in
            Capsule().fill(.primary.opacity(0.11))
            Capsule().fill(.tint).frame(width: geometry.size.width * CGFloat(remaining) / 100)
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}
