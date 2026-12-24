import ServiceManagement
import SwiftUI
import UserNotifications

struct SettingsView: View {
    @Bindable var d: Desk
    @State var login = SMAppService.mainApp.status == .enabled
    @Environment(\.colorScheme) private var colorScheme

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
                LabeledContent("Dark Mode") {
                    if d.data.darkMode != nil {
                        Button("Use System") { d.data.darkMode = nil }
                            .controlSize(.small)
                            .help("Follow the macOS appearance")
                    }
                    Toggle("Dark Mode", isOn: $d.data[darkModeFor: colorScheme])
                        .toggleStyle(.switch)
                        .labelsHidden()
                }
                .onChange(of: d.data.darkMode) { d.settingsChanged?() }
                Toggle("Expand groups by default", isOn: $d.data.expand)
                Toggle("Restore archived tasks on a new turn", isOn: $d.data.resurface)
                Toggle("Notify when Codex requests approval", isOn: $d.data.notify).onChange(of: d.data.notify) {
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
            Section("Usage") {
                Toggle("Show Codex in bottom bar", isOn: $d.data[showsUsage: .codex])
                Toggle("Show Claude in bottom bar", isOn: $d.data[showsUsage: .claude])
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
            ProjectSettingsSection(d: d)
            Button("Quit Thread Board") { NSApp.terminate(nil) }
        }.formStyle(.grouped)
    }
}

struct ProjectSettingsSection: View {
    let d: Desk

    var body: some View {
        Section {
            ForEach(d.data.settingsProjects, id: \.key) { project in
                ProjectSettingsRow(d: d, project: project)
            }
        } header: {
            HStack {
                Text("Projects")
                Spacer()
                Text("\(d.data.projectPins.count) of \(ProjectShortcut.limit) pinned")
                    .font(.caption).foregroundStyle(.secondary)
            }
        } footer: {
            if d.data.projectPins.count >= ProjectShortcut.limit {
                Text("Unpin a project to make room for another.")
            } else {
                Text("Pinned projects appear first in the dock, followed by recent projects.")
            }
        }
    }
}

private struct ProjectSettingsRow: View {
    @Bindable var d: Desk
    let project: ProjectShortcut
    @State private var editing = false

    var body: some View {
        let pinned = d.data.projectPins.contains(project.key)
        HStack(spacing: 8) {
            if d.data.hidden.contains(project.key) {
                // Keep projects hidden by older versions recoverable.
                Button("Show") { d.data.hidden.remove(project.key) }
                    .controlSize(.small)
                    .accessibilityLabel("Show \(project.name)")
            } else {
                Button {
                    d.data.togglePin(project)
                } label: {
                    Image(systemName: pinned ? "pin.fill" : "pin")
                        .foregroundStyle(pinned ? Color.accentColor : Color.secondary)
                        .frame(width: 24, height: 42)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!pinned && !d.data.canPin(project))
                .accessibilityLabel(pinned ? "Unpin \(project.name)" : "Pin \(project.name)")
                .accessibilityAddTraits(pinned ? .isSelected : [])
            }
            Button {
                editing = true
            } label: {
                HStack(spacing: 12) {
                    ProjectIcon(project: project, style: d.data[iconFor: project], size: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(project.name).lineLimit(2).truncationMode(.middle)
                        if project.name != project.key {
                            Text(project.key).font(.caption).foregroundStyle(.secondary)
                                .lineLimit(1).truncationMode(.middle)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Image(systemName: "pencil").foregroundStyle(.secondary)
                }
                .frame(minHeight: 42)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Edit \(project.name)")
            .projectEditor(for: project, style: $d.data[iconFor: project], isPresented: $editing) { name in
                d.data.renameProject(project, to: name)
            }
        }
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
