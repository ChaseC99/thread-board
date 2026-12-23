import SwiftUI
import UserNotifications

final class TaskPanel:NSPanel {
    weak var anchor:NSStatusBarButton?
    var monitor:Any?
    var local:Any?
    var height:CGFloat=360
    override var canBecomeKey:Bool {true}
    init(desk:Desk){
        super.init(contentRect:NSRect(x:0,y:0,width:304,height:360),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        isReleasedWhenClosed=false
        level = .popUpMenu
        collectionBehavior=[.transient,.canJoinAllSpaces,.fullScreenAuxiliary]
        isOpaque=false; backgroundColor = .clear; hasShadow=true;hidesOnDeactivate=false
        let host=NSHostingController(rootView:Compact(d:desk,resize:{[weak self] h in
            guard let self else{return}
            self.height=h
            if self.isVisible {self.position()}
        },close:{[weak self] in self?.dismiss()}))
        host.sizingOptions=[]
        contentViewController=host
        NotificationCenter.default.addObserver(self,selector:#selector(dismiss),name:NSApplication.didChangeScreenParametersNotification,object:nil)
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(dismiss),name:NSWorkspace.activeSpaceDidChangeNotification,object:nil)
    }
    static func bounds(_ visible:NSRect,_ button:NSRect,_ preferred:CGFloat)->NSRect {
        let space=visible.insetBy(dx:6,dy:5)
        let top=min(space.maxY,button.minY-4)
        let width=min(304,space.width)
        let h=min(preferred,484,max(0,top-space.minY))
        return NSRect(x:min(space.maxX-width,max(space.minX,button.midX-width/2)),y:top-h,width:width,height:h)
    }
    func position(){
        guard let b=anchor,let w=b.window,let screen=w.screen else{return}
        let f=Self.bounds(screen.visibleFrame,w.convertToScreen(b.convert(b.bounds,to:nil)),height)
        if frame != f {setFrame(f,display:true)}
    }
    func present(_ b:NSStatusBarButton){
        anchor=b;position();makeKeyAndOrderFront(nil)
        let mask:NSEvent.EventTypeMask=[.leftMouseDown,.rightMouseDown,.otherMouseDown]
        monitor=NSEvent.addGlobalMonitorForEvents(matching:mask){[weak self] _ in self?.dismiss()}
        local=NSEvent.addLocalMonitorForEvents(matching:mask.union(.keyDown)){[weak self] e in
            if e.type == .keyDown { if e.keyCode==53 {self?.dismiss();return nil} }
            else if e.window != self && e.window != self?.anchor?.window && e.window?.level != .popUpMenu {self?.dismiss()}
            return e
        }
    }
    @objc func dismiss(){
        if let m=monitor {NSEvent.removeMonitor(m);monitor=nil}
        if let l=local {NSEvent.removeMonitor(l);local=nil}
        orderOut(nil)
    }
}

final class Delegate:NSObject,NSApplicationDelegate,NSWindowDelegate,UNUserNotificationCenterDelegate,NSMenuItemValidation {
    let d=Desk()
    var window:NSWindow!
    var item:NSStatusItem?
    lazy var pop=TaskPanel(desk:d)
    func applicationDidFinishLaunching(_ notification:Notification){
        UNUserNotificationCenter.current().delegate=self
        let menu=NSMenu()
        let main=NSMenuItem();menu.addItem(main)
        let app=NSMenu();main.submenu=app
        let prefs=app.addItem(withTitle:"Settings…",action:#selector(settings),keyEquivalent:",");prefs.target=self
        app.addItem(.separator())
        app.addItem(withTitle:"Quit Thread Board",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let edit=NSMenuItem();menu.addItem(edit);let em=NSMenu(title:"Edit");edit.submenu=em
        for (name,key) in [("Cut","x"),("Copy","c"),("Paste","v"),("Select All","a")] {
            em.addItem(withTitle:name,action:NSSelectorFromString(name=="Select All" ? "selectAll:":name.lowercased()+":"),keyEquivalent:key)
        }
        let task=NSMenuItem();menu.addItem(task);let tm=NSMenu(title:"Tasks");task.submenu=tm
        tm.addItem(withTitle:"Group Selection…",action:#selector(group),keyEquivalent:"g").target=self
        tm.addItem(withTitle:"Archive Selected",action:#selector(archiveSelected),keyEquivalent:"\u{7f}").target=self
        tm.addItem(withTitle:"Show Task Menu",action:#selector(toggle),keyEquivalent:"m").target=self
        tm.items.last?.keyEquivalentModifierMask=[.command,.shift]
        tm.addItem(withTitle:"Close",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        NSApp.mainMenu=menu
        window=NSWindow(contentViewController:NSHostingController(rootView:MainView(d:d)))
        window.delegate=self
        window.styleMask=[.titled,.closable,.miniaturizable,.resizable]
        window.collectionBehavior=[.fullScreenPrimary,.fullScreenAllowsTiling];window.contentMinSize=NSSize(width:280,height:320);window.title="Thread Board";window.setContentSize(.init(width:860,height:590));window.center()
        window.setFrameAutosaveName("AgentDeskMain");if let screen=NSScreen.main,!screen.visibleFrame.contains(window.frame){window.center()};window.isReleasedWhenClosed=false
        d.settingsChanged={ [weak self] in self?.configure() }
        d.openWindow={ [weak self] in self?.show() }
        configure();d.start()
        if CommandLine.arguments.contains("--narrow"){window.setContentSize(.init(width:310,height:590));window.center()}
        if CommandLine.arguments.contains("--menu") { DispatchQueue.main.asyncAfter(deadline:.now()+3){self.toggle()} }
        if CommandLine.arguments.contains("--show") || !UserDefaults.standard.bool(forKey:"opened") {
            show();UserDefaults.standard.set(true,forKey:"opened")
        }
    }
    @objc func group(){d.group(d.selection)}
    private var archiveSelection:Set<String> {
        guard window?.isKeyWindow==true, !(window.firstResponder is NSTextView) else {return []}
        return d.archivableSelection
    }
    func validateMenuItem(_ menuItem:NSMenuItem)->Bool {
        menuItem.action != #selector(archiveSelected) || !archiveSelection.isEmpty
    }
    @objc func archiveSelected(){
        let ids=archiveSelection
        if !ids.isEmpty {d.archive(ids)}
    }
    @objc func settings(){d.selected="settings";show()}
    func configure(){
        NSApp.setActivationPolicy(d.data.dock || !d.data.menu ? .regular:.accessory)
        if d.data.menu,item == nil {
            item=NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
            let b=item?.button
            b?.image=NSImage(named:"OperatorTemplate")
            b?.image?.accessibilityDescription="Thread Board"
            b?.toolTip="Thread Board";b?.target=self;b?.action=#selector(toggle)
        } else if !d.data.menu,let i=item {NSStatusBar.system.removeStatusItem(i);item=nil}
    }
    @objc func toggle(){
        if pop.isVisible {pop.dismiss()}
        else if let b=item?.button {if d.last.map({Date().timeIntervalSince($0)>60}) ?? true {d.refresh()};pop.present(b)}
    }
    func show(){pop.dismiss();NSApp.activate(ignoringOtherApps:true);window.makeKeyAndOrderFront(nil);d.boardVisible=true}
    func windowWillClose(_ notification: Notification) { d.boardVisible = false }
    func windowDidMiniaturize(_ notification: Notification) { d.boardVisible = false }
    func windowDidDeminiaturize(_ notification: Notification) { d.boardVisible = true }
    func applicationDidBecomeActive(_ notification:Notification){d.tick()}
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool {show();return true}
    func applicationWillTerminate(_ notification:Notification){d.pulse?.invalidate();d.timer?.invalidate();d.feed.close()}
    func userNotificationCenter(_ center:UNUserNotificationCenter,willPresent notification:UNNotification,withCompletionHandler completionHandler:@escaping (UNNotificationPresentationOptions)->Void){completionHandler([.banner])}
    func userNotificationCenter(_ center:UNUserNotificationCenter,didReceive response:UNNotificationResponse,withCompletionHandler completionHandler:@escaping ()->Void){
        DispatchQueue.main.async{if let e=self.d.data.tasks[response.notification.request.identifier]{self.d.open(e)};completionHandler()}
    }
}
signal(SIGPIPE,SIG_IGN)
let app=NSApplication.shared
let delegate=Delegate()
app.delegate=delegate
app.run()
