import SwiftUI
import UserNotifications

@MainActor final class Delegate:NSObject,NSApplicationDelegate,NSWindowDelegate,UNUserNotificationCenterDelegate,NSMenuItemValidation {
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
        em.addItem(withTitle:"Undo Archive",action:#selector(undoEdit),keyEquivalent:"z").target=self
        em.addItem(.separator())
        for (name,key) in [("Cut","x"),("Copy","c"),("Paste","v"),("Select All","a")] {
            em.addItem(withTitle:name,action:NSSelectorFromString(name=="Select All" ? "selectAll:":name.lowercased()+":"),keyEquivalent:key)
        }
        let task=NSMenuItem();menu.addItem(task);let tm=NSMenu(title:"Tasks");task.submenu=tm
        tm.addItem(withTitle:"Refresh History",action:#selector(refreshHistory),keyEquivalent:"r").target=self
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
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(appChanged), name: name, object: nil)
        }
        configure();d.start()
        if CommandLine.arguments.contains("--narrow"){window.setContentSize(.init(width:310,height:590));window.center()}
        if CommandLine.arguments.contains("--menu") { DispatchQueue.main.asyncAfter(deadline:.now()+3){self.toggle()} }
        if CommandLine.arguments.contains("--show") || !UserDefaults.standard.bool(forKey:"opened") {
            show();UserDefaults.standard.set(true,forKey:"opened")
        }
    }
    @objc func appChanged(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.bundleIdentifier == "com.openai.codex" else { return }
        d.codexRunning = notification.name == NSWorkspace.didLaunchApplicationNotification
    }
    @objc func group(){d.group(d.selection)}
    private var archiveSelection:Set<String> {
        guard window?.isKeyWindow==true, !(window.firstResponder is NSTextView) else {return []}
        return d.archivableSelection
    }
    private var canUndoArchive: Bool {
        guard let key = NSApp.keyWindow, !(key.firstResponder is NSTextView) else { return false }
        return (key is TaskPanel || (key === window && d.selected != "settings")) && d.canUndoArchive
    }
    func validateMenuItem(_ menuItem:NSMenuItem)->Bool {
        if menuItem.action == #selector(undoEdit) {
            if let editor = NSApp.keyWindow?.firstResponder as? NSTextView {
                menuItem.title = editor.undoManager?.undoMenuItemTitle ?? "Undo"
                return editor.undoManager?.canUndo == true
            }
            menuItem.title = "Undo Archive"
            return canUndoArchive
        }
        return menuItem.action != #selector(archiveSelected) || !archiveSelection.isEmpty
    }
    @objc func undoEdit() {
        if let editor = NSApp.keyWindow?.firstResponder as? NSTextView {
            editor.undoManager?.undo()
        } else if canUndoArchive {
            d.undoArchive()
        }
    }
    @objc func archiveSelected(){
        let ids=archiveSelection
        if !ids.isEmpty {d.archive(ids)}
    }
    @objc func refreshHistory(){if !d.checking {d.manualRefresh()}}
    @objc func settings(){d.selected="settings";show()}
    func configure(){
        NSApp.appearance = d.data.darkMode.flatMap { NSAppearance(named: $0 ? .darkAqua : .aqua) }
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
        else if let b=item?.button {pop.present(b)}
    }
    func show(){pop.dismiss();NSApp.activate(ignoringOtherApps:true);window.makeKeyAndOrderFront(nil)}
    func windowDidChangeOcclusionState(_ notification: Notification) {
        d.boardVisible = window.occlusionState.contains(.visible)
        if d.boardVisible { d.refreshIfNeeded() }
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool {show();return true}
    func applicationWillTerminate(_ notification:Notification){d.feed.close()}
    nonisolated func userNotificationCenter(_ center:UNUserNotificationCenter,willPresent notification:UNNotification,withCompletionHandler completionHandler:@escaping (UNNotificationPresentationOptions)->Void){completionHandler([.banner])}
    nonisolated func userNotificationCenter(_ center:UNUserNotificationCenter,didReceive response:UNNotificationResponse,withCompletionHandler completionHandler:@escaping ()->Void){
        let id = response.notification.request.identifier
        DispatchQueue.main.async {
            if let entry = self.d.data.tasks[id] { self.d.open(entry) }
            completionHandler()
        }
    }
}
signal(SIGPIPE,SIG_IGN)
let app=NSApplication.shared
let delegate = MainActor.assumeIsolated { Delegate() }
app.delegate=delegate
app.run()
