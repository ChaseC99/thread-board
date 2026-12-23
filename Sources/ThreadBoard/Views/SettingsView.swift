import ServiceManagement
import SwiftUI
import UserNotifications

struct SettingsView: View {
    var narrow: Bool
    @Bindable var d: Desk
    @State var login = SMAppService.mainApp.status == .enabled

    var body: some View {
        Form {
            Section("General") {
                Toggle("Launch at login", isOn: $login).onChange(of: login) {
                    do {
                        if login { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                    } catch { d.error = error.localizedDescription }
                    if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
                    login = SMAppService.mainApp.status == .enabled
                }
                Toggle("Show in menu bar", isOn: $d.data.menu).onChange(of: d.data.menu) {
                    if !d.data.menu { d.data.dock = true }
                    d.settingsChanged?()
                }
                Toggle("Show in Dock", isOn: $d.data.dock).disabled(!d.data.menu).onChange(of: d.data.dock) {
                    d.settingsChanged?()
                }
                Toggle("Expand groups by default", isOn: $d.data.expand)
                Toggle("Restore archived tasks on a new turn", isOn: $d.data.resurface)
                Toggle("Notify when approval is requested", isOn: $d.data.notify).onChange(of: d.data.notify) {
                    if d.data.notify {
                        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { ok, _ in
                            if !ok {
                                DispatchQueue.main.async {
                                    d.data.notify = false
                                    d.error = "Enable notifications in System Settings."
                                }
                            }
                        }
                    }
                }
            }
            Section("Codex") {
                LabeledContent("Local history", value: d.online ? "Connected" : "Unavailable")
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        if let last = d.last {
                            Text("Updated \(last, format: .dateTime.hour().minute())")
                                .help("Last successful history refresh")
                        } else {
                            Text("No updates yet")
                        }
                        if !d.result.isEmpty { Text(d.result).font(.caption) }
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Refresh", systemImage: "arrow.clockwise", action: d.manualRefresh)
                        .help("Refresh local history (⌘R)")
                        .disabled(d.checking)
                }
                HookSetup(d: d)
                LabeledContent("Trusted activity hooks", value: d.trusted < 0 ? "Unknown" : "\(d.trusted) of 5")
                Text(
                    "Review the five Thread Board hooks in Codex → Settings → Hooks. Approval alerts are hints. Long-running tasks without recent activity may show Unknown."
                ).font(.callout).foregroundStyle(.secondary)
                Button("Import up to 100 recent chats") {
                    d.refresh(true, limit: 100)
                }
            }
            Section("Projects") {
                if !narrow {
                    HStack {
                        Text("Show project")
                        Spacer()
                        Text("Display name").frame(width: 190, alignment: .leading)
                    }.font(.caption.weight(.medium)).foregroundStyle(.secondary)
                }
                ForEach(d.data.projectNames, id: \.self) { p in
                    let layout =
                        narrow
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                        : AnyLayout(HStackLayout(spacing: 12))
                    layout {
                        Toggle(
                            isOn: Binding(
                                get: { !d.data.hidden.contains(p) },
                                set: { if $0 { d.data.hidden.remove(p) } else { d.data.hidden.insert(p) } })
                        ) {
                            Text(p).lineLimit(1).truncationMode(.middle)
                        }.toggleStyle(.checkbox).frame(maxWidth: .infinity, alignment: .leading).help(p)
                        TextField(
                            "",
                            text: Binding(
                                get: { d.data.projects[p] ?? "" }, set: { d.data.projects[p] = $0.isEmpty ? nil : $0 }),
                            prompt: Text(narrow ? "Display name" : p)
                        )
                        .labelsHidden().multilineTextAlignment(.leading).textFieldStyle(.roundedBorder)
                        .frame(width: narrow ? nil : 190).frame(maxWidth: narrow ? .infinity : nil)
                        .accessibilityLabel("Display name for " + p)
                    }.padding(.vertical, 2)
                }
            }
            Button("Quit Thread Board") { NSApp.terminate(nil) }
        }.formStyle(.grouped)
    }
}

private struct HookSetup: View {
    let d: Desk
    @State private var confirm = false
    @State private var installed = false

    var body: some View {
        LabeledContent("Live activity") {
            Button(installed ? "Remove Hooks…" : "Set Up Hooks…") { confirm = true }
                .confirmationDialog(
                    installed
                        ? "Remove the Thread Board hook definitions? History refresh will continue."
                        : "Add five local hooks to ~/.codex/hooks.json?", isPresented: $confirm
                ) {
                    Button(installed ? "Remove Hooks" : "Add Hooks") {
                        do {
                            if installed {
                                guard Hooks.installed else { return }
                                try FileManager.default.removeItem(at: Hooks.path)
                            } else {
                                guard !FileManager.default.fileExists(atPath: Hooks.path.path) else {
                                    d.error = "Existing hooks.json preserved. Review it before adding hooks."
                                    return
                                }
                                try Hooks.setup()
                            }
                            installed = Hooks.installed
                            d.trusted = -1
                            Task { d.trusted = await d.withFeed { $0.trustedHooks() } ?? -1 }
                        } catch { d.error = error.localizedDescription }
                    }
                } message: {
                    Text(
                        "Thread Board stores the latest event, its time, the turn ID and the last prompt time per chat. Codex requires your review before hooks run."
                    )
                }
        }
        .onChange(of: d.manualRevision, initial: true) { installed = Hooks.installed }
    }
}
