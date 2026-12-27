import Foundation
import SwiftUI
import Testing
import UniformTypeIdentifiers

@testable import ThreadBoard

@MainActor
final class BoardTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let board: Desk
    private let other = Entry(
        id: UUID().uuidString, title: "Two", path: "/b/B", updated: 1,
        activity: .init(turn: "1", event: "completed", time: 10), lastPromptAt: 8)

    init() {
        board = Desk(support: root)
        board.online = true
        board.codexRunning = true
        board.now = 100
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    @Test func darkModeFollowsSystemUntilOverridden() {
        board.data.ingest(other)
        let saved = Desk(support: root)
        #expect(saved.data.darkMode == nil)
        #expect(saved.data[darkModeFor: .dark])
        #expect(!saved.data[darkModeFor: .light])

        saved.data[darkModeFor: .light] = true
        let dark = Desk(support: root)
        #expect(dark.data[darkModeFor: .light])
        dark.data[darkModeFor: .dark] = false
        let light = Desk(support: root)
        #expect(!light.data[darkModeFor: .dark])

        light.data.darkMode = nil
        #expect(Desk(support: root).data == board.data)
    }

    @Test func usageVisibilityPersistsIndependently() throws {
        #expect(board.data[showsUsage: .codex] && board.data[showsUsage: .claude])
        board.data.ingest(other)
        let oldFile = try Data(contentsOf: board.file)
        #expect(!String(decoding: oldFile, as: UTF8.self).contains("hiddenUsage"))

        let saved = Desk(support: root)
        #expect(saved.data[showsUsage: .codex] && saved.data[showsUsage: .claude])
        saved.data[showsUsage: .claude] = false
        let codexOnly = Desk(support: root)
        #expect(codexOnly.data[showsUsage: .codex] && !codexOnly.data[showsUsage: .claude])
        codexOnly.boardVisible = true
        codexOnly.checkClaudeUsage(true)
        #expect(!codexOnly.claudeUsageBusy)

        codexOnly.data[showsUsage: .codex] = false
        let neither = Desk(support: root)
        #expect(!neither.data[showsUsage: .codex] && !neither.data[showsUsage: .claude])
        neither.data[showsUsage: .claude] = true
        let claudeOnly = Desk(support: root)
        #expect(!claudeOnly.data[showsUsage: .codex] && claudeOnly.data[showsUsage: .claude])
        claudeOnly.data[showsUsage: .codex] = true
        #expect(Desk(support: root).data == board.data)
    }

    @Test func hiddenUsageRingsLeaveNoFooterGap() throws {
        func width(codex: Bool, claude: Bool, leading: Bool) throws -> Int {
            board.data[showsUsage: .codex] = codex
            board.data[showsUsage: .claude] = claude
            // Keep a measurable sibling even when neither ring is present.
            let footer = HStack(spacing: 0) {
                UsageButtons(d: board, leading: leading)
                Color.clear.frame(width: 10, height: 32)
            }.fixedSize()
            let image = try #require(ImageRenderer(content: footer).cgImage)
            return image.width - 10
        }
        for leading in [true, false] {
            let both = try width(codex: true, claude: true, leading: leading)
            let codex = try width(codex: true, claude: false, leading: leading)
            let claude = try width(codex: false, claude: true, leading: leading)
            let neither = try width(codex: false, claude: false, leading: leading)
            #expect(codex == claude && codex > 0 && both > codex)
            #expect(neither == 0)
        }
    }

    @Test func projectFolders() {
        let codexRoot = URL.documentsDirectory.appendingPathComponent("Codex").path
        func chat(_ path: String) -> Entry {
            Entry(id: UUID().uuidString, title: "Example", path: path, updated: 1)
        }
        let loose = chat(codexRoot + "/2026-12-23/are")
        let project = chat("/work/2026-12-23/are")
        #expect(loose.project == nil && chat(codexRoot + "/2026-12-22/peo/").project == nil, "dated Codex chat folders")
        #expect(chat(codexRoot + "/2026-12-22/longer-name").project == nil, "chat folder length is irrelevant")
        #expect(chat(codexRoot + "/work/peo").project == "peo", "ordinary folder inside Codex")
        #expect(chat(loose.path + "/repo").project == "repo", "nested project inside a chat folder")
        board.data.ingest(loose)
        #expect(board.data.settingsProjects.isEmpty, "no generated folders in project settings")
        board.data.ingest(project)
        board.data.projects["are"] = "Real project"
        #expect(
            board.project(loose) == nil && board.project(project) == "Real project", "aliases only apply to projects")
        board.data.hidden = ["are"]
        #expect(board.blocks().map(\.id) == [loose.id], "a hidden project cannot hide a chat with the same folder name")
    }

    @Test func recentProjectShortcuts() {
        func chat(_ path: String, _ sent: Double) -> Entry {
            Entry(id: path, title: "Chat", path: path, updated: 100 - sent, lastPromptAt: sent)
        }
        let loose = URL.documentsDirectory.appending(path: "Codex/2026-12-23/chat").path
        var first = chat("/work/one", 1)
        board.ingest([
            chat("/work/oldest", 0.1), chat("/work/older", 0.2), chat("/work/old", 0.3),
            chat("/work/six", 0.4), first, chat("/work/two", 2), chat("/work/three", 3), chat("/work/four", 4),
            chat("/work/five", 5), chat("/other/five", 6), chat("/work/hidden", 7),
            chat(loose, 8), chat("relative", 9),
        ])
        board.data.hidden = ["hidden"]
        board.data.projects["five"] = "Five"
        board.archive(["/work/three"])
        let shortcuts = board.data.recentProjects
        #expect(shortcuts.map(\.name) == ["Five", "four", "one", "six", "three", "two"])
        #expect(shortcuts.first?.path == "/other/five")
        first.accept(.init(turn: "follow-up", event: "UserPromptSubmit", time: 10))
        board.ingest([first])
        #expect(board.data.recentProjects == shortcuts)
        board.ingest([chat("/work/old", 11)])
        #expect(board.data.recentProjects.map(\.name) == ["Five", "four", "old", "one", "three", "two"])
        board.data.hidden.formUnion(["one", "two", "four", "five", "six", "old", "older", "oldest"])
        #expect(board.data.recentProjects.map(\.name) == ["three"])
    }

    @Test func recentProjectsSortByDisplayNameWithStableTies() {
        board.data.projects = ["alpha": "Shared", "beta": "Shared", "gamma": "First"]
        for (index, key) in ["alpha", "beta", "gamma"].enumerated() {
            board.data.ingest(Entry(id: key, title: "Chat", path: "/work/\(key)", updated: Double(index)))
        }
        #expect(board.data.recentProjects.map(\.key) == ["gamma", "alpha", "beta"])
        board.data.ingest(Entry(id: "alpha", title: "Chat", path: "/work/alpha", updated: 4, lastPromptAt: 4))
        #expect(board.data.recentProjects.map(\.key) == ["gamma", "alpha", "beta"])
    }

    @Test func pinnedProjectsLeadTheDock() throws {
        for index in 1...7 {
            board.data.ingest(Entry(id: "\(index)", title: "Thread", path: "/work/app-\(index)", updated: Double(index)))
        }
        let settings = board.data.settingsProjects
        let threads = board.blocks().map(\.id)
        #expect(board.data.projectPins.isEmpty)
        board.data.togglePin(settings[1])
        board.data.togglePin(settings[0])
        board.data.togglePin(settings[5])
        #expect(board.data.recentProjects.map(\.key) == ["app-2", "app-1", "app-6", "app-4", "app-5", "app-7"])
        #expect(board.blocks().map(\.id) == threads)
        #expect(board.data.hidden.isEmpty)
        board.data.renameProject(settings[1], to: "Two")
        board.data.ingest(Entry(id: "new", title: "Checkout", path: "/other/app-1", updated: 9))
        let saved = Desk(support: root)
        #expect(saved.data.recentProjects.map(\.name) == ["Two", "app-1", "app-6", "app-4", "app-5", "app-7"])
        #expect(saved.data.recentProjects[1].path == "/other/app-1")
        saved.data.togglePin(settings[1])
        #expect(saved.data.recentProjects.map(\.key) == ["app-1", "app-6", "app-3", "app-4", "app-5", "app-7"])
        saved.data.togglePin(settings[5])
        saved.data.togglePin(settings[0])
        #expect(Desk(support: root).data.projectPins.isEmpty)
        #expect(saved.data.recentProjects.map(\.key) == ["app-1", "app-3", "app-4", "app-5", "app-6", "app-7"])
    }

    @Test func dockAllowsSixPins() {
        for index in 1...7 {
            board.data.ingest(Entry(id: "\(index)", title: "Thread", path: "/work/app-\(index)", updated: Double(index)))
        }
        let projects = board.data.settingsProjects
        for project in projects.prefix(5) { board.data.togglePin(project) }
        #expect(board.data.recentProjects.last?.key == "app-7")
        #expect(board.data.canPin(projects[5]))
        board.data.togglePin(projects[5])
        #expect(!board.data.canPin(projects[6]))
        board.data.togglePin(projects[6])
        #expect(board.data.projectPins == ["app-1", "app-2", "app-3", "app-4", "app-5", "app-6"])
        #expect(board.data.recentProjects.map(\.key) == board.data.projectPins)
        board.data.togglePin(projects[2])
        board.data.togglePin(projects[6])
        #expect(board.data.projectPins == ["app-1", "app-2", "app-4", "app-5", "app-6", "app-7"])
    }

    @Test func settingsIncludeHiddenAndOlderProjects() throws {
        for index in 1...7 {
            board.data.ingest(Entry(id: "\(index)", title: "Thread", path: "/work/app-\(index)", updated: Double(index)))
        }
        board.data.ingest(Entry(id: "other", title: "Other checkout", path: "/other/app-7", updated: 8))
        board.data.hidden = ["app-7"]
        let settings = board.data.settingsProjects
        #expect(settings.map(\.key) == (1...7).map { "app-\($0)" })
        let hidden = try #require(settings.last)
        #expect(hidden.path == "/other/app-7")
        #expect(!board.data.recentProjects.contains(hidden))
        board.data.renameProject(hidden, to: "QR Me (Web)")
        board.data[iconFor: hidden].overlay = .symbol(.web)
        let restored = Desk(support: root)
        #expect(restored.data.hidden.contains(hidden.key))
        #expect(restored.data.settingsProjects.last?.name == "QR Me (Web)")
        restored.data.hidden.remove(hidden.key)
        let dock = try #require(restored.data.recentProjects.last)
        #expect(dock == restored.data.settingsProjects.last)
        #expect(restored.data[iconFor: dock].badge == .symbol(.web))
        restored.data[iconFor: dock].overlay = .none
        #expect(restored.data[iconFor: hidden].badge == .none)
    }

    @Test func projectDockLayout() {
        #expect(BoardExtrasLayout(height: 500, count: 0).dock.rows == 0)
        #expect(BoardExtrasLayout(height: 500, count: 3).dock.rows == 1)
        #expect(BoardExtrasLayout(height: 500, count: 4).dock.rows == 2)
        #expect(BoardExtrasLayout(height: 137, count: 6).dock.rows == 0)
        #expect(BoardExtrasLayout(height: 138, count: 6).dock.capacity == 3)
        #expect(BoardExtrasLayout(height: 209, count: 6).dock.capacity == 3)
        let compact = BoardExtrasLayout(height: 210, count: 6).dock
        #expect(compact.compact && compact.capacity == 6)
        let full = BoardExtrasLayout(height: 248, count: 6).dock
        #expect(!full.compact && full.capacity == 6)
        for layout in [compact, full] {
            #expect(layout.topInset >= 6)
            #expect(layout.rowSpacing > 0)
            #expect(layout.height + layout.topInset == 2 * layout.rowHeight + layout.rowSpacing)
        }
        for height in 60...900 {
            let layout = BoardExtrasLayout(height: CGFloat(height), count: 6)
            var used: CGFloat = layout.compactLinks ? 48 : 146
            if layout.dock.rows > 0 { used += layout.gap + layout.dock.height }
            if layout.showActivity {
                #expect(layout.gap >= BoardExtrasLayout.pagerHeight)
                used += BoardExtrasLayout.activityHeight + layout.gap
            }
            #expect(used <= CGFloat(height))
        }
    }

    @Test func renameProjectFromDock() throws {
        board.ingest([other])
        let original = try #require(board.data.recentProjects.first)
        board.data[iconFor: original].overlay = .symbol(.web)
        board.data.renameProject(original, to: "  QR Me (Web) ")
        let restored = Desk(support: root)
        let renamed = try #require(restored.data.recentProjects.first)
        #expect(renamed.id == original.id && renamed.newChatURL == original.newChatURL)
        #expect(renamed.name == "QR Me (Web)" && restored.project(other) == renamed.name)
        #expect(restored.data[iconFor: renamed].overlay == .symbol(.web))
        restored.data.renameProject(renamed, to: "  ")
        #expect(restored.data.projects[original.key] == nil)
        #expect(restored.data.recentProjects.first == original)
    }

    @Test func projectIconChoices() throws {
        let ios = ProjectShortcut(name: "QR Me (iOS)", path: "/ios/QR-Me")
        let android = ProjectShortcut(name: "QR Me (Android)", path: "/android/QRMe")
        let renamed = ProjectShortcut(name: "Renamed", path: "/other/QR-Me")
        let oldData = try JSONEncoder().encode(StateFile())
        let oldBoard = try JSONDecoder().decode(StateFile.self, from: oldData)
        #expect(oldBoard[iconFor: ios].base == .initial)
        #expect(oldBoard[iconFor: ios].badge == .none)
        let legacy = ProjectIconStyle(base: .automatic, overlay: .automatic)
        #expect(legacy.iconData == nil && legacy.badge == .none)
        board.data[iconFor: ios].overlay = .symbol(.apple)
        board.data[iconFor: ios].base = .initial
        board.data[iconFor: android] = .init(base: .image("/app.png"), overlay: .image("/badge.png"))
        let saved = Desk(support: root).data
        #expect(saved[iconFor: renamed] == ProjectIconStyle(base: .initial, overlay: .symbol(.apple)))
        #expect(saved[iconFor: android] == board.data[iconFor: android])
        #expect(saved[iconFor: android].iconData == nil && saved[iconFor: android].badge == .none)
        board.data[iconFor: ios] = ProjectIconStyle()
        #expect(board.data.projectIcons?[ios.key] == nil)
    }

    private func projectPNG() throws -> Data {
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 256, pixelsHigh: 256, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        return try #require(bitmap.representation(using: .png, properties: [:]))
    }

    @Test func projectImageDrops() async throws {
        func drop(_ provider: NSItemProvider) async -> Data? {
            await withCheckedContinuation { continuation in
                let accepted = ProjectArtwork.importDrop([provider]) { continuation.resume(returning: $0) }
                if !accepted { continuation.resume(returning: nil) }
            }
        }
        let png = try projectPNG()
        let file = root.appending(path: "My Logo.png")
        try png.write(to: file)
        let expected = try #require(ProjectArtwork.importImage(file))
        let finder = NSItemProvider(item: file.dataRepresentation as NSData, typeIdentifier: UTType.fileURL.identifier)
        let image = NSItemProvider(item: png as NSData, typeIdentifier: UTType.png.identifier)
        #expect(await drop(finder) == expected)
        #expect(await drop(NSItemProvider(object: file as NSURL)) == expected)
        #expect(await drop(image) == expected)
        #expect(try Data(contentsOf: file) == png)

        try Data("invalid image".utf8).write(to: file)
        #expect(await drop(finder) == nil)
        #expect(!ProjectArtwork.importDrop([image, finder]) { _ in })
        #expect(!ProjectArtwork.importDrop([NSItemProvider(object: "thread" as NSString)]) { _ in })
    }

    @Test func manualProjectImagesSurviveMovingOriginal() throws {
        let png = try projectPNG()
        let project = ProjectShortcut(name: "QR Me (Web)", path: root.path)
        let file = root.appending(path: "favicon.png")
        try png.write(to: file)
        #expect(board.data[iconFor: project].iconData == nil)
        let icon = try #require(ProjectArtwork.importImage(file))
        let badge = try #require(ProjectArtwork.importImage(file, badge: true))
        board.data[iconFor: project] = .init(base: .thumbnail(icon), overlay: .thumbnail(badge))
        #expect(try Data(contentsOf: file) == png)
        try FileManager.default.removeItem(at: file)
        let saved = Desk(support: root).data[iconFor: project]
        #expect(saved.iconData.flatMap(ProjectArtwork.decode)?.width == 84)
        #expect(saved.badge == .thumbnail(badge))
        #expect(ProjectArtwork.decode(badge)?.width == 48)
        #expect(!String(decoding: try JSONEncoder().encode(saved), as: UTF8.self).contains("favicon.png"))
    }

    @Test func newChatInProject() throws {
        let folder = root.appending(path: "C++ & café #1?prompt=100%")
        let project = ProjectShortcut(name: "Alias", path: folder.path)
        board.ingest([other])
        board.open(other, using: { _ in true })
        board.newChat(in: project, using: { _ in false })
        #expect(board.isCurrent(other) && !board.error.isEmpty)
        board.error = ""
        var opened: URL?
        board.newChat(in: project) { opened = $0; return true }
        let url = try #require(opened)
        #expect(url.absoluteString.hasPrefix("codex://new?path="))
        #expect(!url.absoluteString.contains("+"))
        #expect(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems == [
            URLQueryItem(name: "path", value: folder.path)
        ])
        #expect(board.isCurrent(other) && board.error.isEmpty, "choosing a project isn't a send")
        #expect(!FileManager.default.fileExists(atPath: folder.path), "Codex resolves the folder, not Thread Board")
    }

    @Test func projectSuggestionsFollowTheCurrentList() {
        let loose = URL.documentsDirectory.appending(path: "Codex/2026-12-23/map").path
        let paths = ["/a/map-kit", "/b/map-kit", "/a/atlas", "/a/roadmap", "/a/map-hidden", "/map/tools", loose]
        board.ingest(paths.map { Entry(id: $0, title: "Map notes", path: $0, updated: 90) })
        board.data.projects = ["atlas": "Map Editor", "map-kit": "Map Editor", "roadmap": "A Roadmap"]
        board.data.hidden = ["map-hidden"]
        let group = Folder(name: "Maps")
        board.data.groups = [group]
        board.data.move(["/a/roadmap", "/a/atlas"], to: group.id)
        board.archive(["/a/atlas"])

        func suggestions(_ text: String) -> [String] {
            board.search.text = text
            return board.projectSuggestions(in: board.blocks()).map(\.key)
        }
        #expect(suggestions("  ").isEmpty)
        #expect(suggestions("notes").isEmpty)
        #expect(suggestions("  MaP ") == ["atlas", "map-kit", "roadmap"])
        #expect(suggestions("EDITOR") == ["atlas", "map-kit"])
        #expect(suggestions("kit") == ["map-kit"])
        board.selected = group.id
        #expect(suggestions("map") == ["atlas", "roadmap"])
        board.selected = "loose"
        #expect(suggestions("map") == ["map-kit"])
        board.selected = "done"
        #expect(suggestions("map") == ["atlas"])
    }

    @Test func outsideClickOnlyDismissesEmptyUnfilteredSearch() {
        let search = TaskSearch(d: board, small: true, suggestions: [])
        #expect(search.canDismissOnOutsideClick)
        board.search.text = "map"
        #expect(!search.canDismissOnOutsideClick)
        board.search = BoardSearch(project: "atlas")
        #expect(!search.canDismissOnOutsideClick)

        let group = Folder(name: "Maps")
        board.data.groups = [group]
        board.search.project = nil
        #expect(search.canDismissOnOutsideClick)
        for scope in ["loose", "done", group.id] {
            board.selectSearchScope(scope)
            #expect(!search.canDismissOnOutsideClick)
        }
        board.selectSearchScope("all")
        #expect(search.canDismissOnOutsideClick)
    }

    @Test func changingSearchScopeKeepsTheProjectAndQuery() {
        let group = Folder(name: "Maps")
        board.data.groups = [group]
        for (id, title, project) in [
            ("inGroup", "Tile cache", "atlas"), ("loose", "Tile size", "atlas"),
            ("older", "Tile colors", "atlas"), ("otherProject", "Tile cache", "notes"),
            ("otherTitle", "Login", "atlas")
        ] {
            board.data.ingest(Entry(id: id, title: title, path: "/work/" + project, updated: 90))
        }
        board.data.move(["inGroup"], to: group.id)
        board.archive(["older"])
        let query = BoardSearch(text: "tile", project: "atlas")
        board.search = query

        func matches(_ scope: String) -> Set<String> {
            board.selectSearchScope(scope)
            #expect(board.selected == scope && board.search == query)
            return Set(board.blocks().flatMap(\.items).map(\.id))
        }
        #expect(matches(group.id) == ["inGroup"])
        #expect(matches("loose") == ["loose", "older"])
        #expect(matches("done") == ["older"])
        #expect(matches("all") == ["inGroup", "loose", "older"])
        board.selected = "settings"
        #expect(board.search.isEmpty)
    }

    @Test func selectedProjectFiltersByFolderAndAllowsMoreText() {
        let first = Entry(id: "first", title: "Login", path: "/work/map", updated: 5)
        let second = Entry(id: "second", title: "Share", path: "/copy/map", updated: 6)
        let unrelated = Entry(id: "other", title: "Login to Atlas", path: "/work/map-kit", updated: 10_000)
        board.ingest([first, second, unrelated])
        board.data.projects = ["map": "Atlas", "map-kit": "Atlas"]
        let group = Folder(name: "Map")
        board.data.groups = [group]
        board.data.move([first.id, unrelated.id], to: group.id)
        board.now = 10_000

        board.search = BoardSearch(project: "map")
        let blocks = board.blocks()
        #expect(blocks.map(\.items) == [[first], [second]])
        #expect(blocks.map(\.archived) == [false, true], "the active group stays recent")
        #expect(board.blocks(menu: true).flatMap(\.items).count == 3)
        board.search.text = "login"
        #expect(board.blocks().flatMap(\.items) == [first])
        #expect(board.projectSuggestions(in: board.blocks()).isEmpty)
        board.search.project = nil
        #expect(board.blocks().flatMap(\.items) == [first, unrelated])
        board.search = BoardSearch(text: "share", project: "map")
        board.selected = "done"
        #expect(board.search.isEmpty)
    }

    @Test func groupOrderingAndSearch() {
        let first = Entry(
            id: UUID().uuidString, title: "One", path: "/a/A", updated: 1,
            activity: .init(turn: "3", event: "Interrupt", time: 100), lastPromptAt: 10)
        let group = Folder(name: "Both")
        board.data.ingest(first)
        board.data.ingest(other)
        board.data.done[first.id] = "2"
        board.data.aliases[first.id] = "Test"
        board.data.groups = [group]
        board.data.move([first.id, other.id], to: group.id)
        #expect(board.blocks(menu: true).first?.group == nil, "single")
        board.data.done = [:]
        #expect(board.blocks(menu: true).first?.items.count == 2, "group")
        board.search.text = "test"
        #expect(board.blocks().first?.items.count == 1, "alias search")
        board.search.text = ""
        board.data.hidden = ["A"]
        #expect(board.blocks().first?.items.first?.id == other.id, "filter")
        board.data.hidden = []
        var earlier = other
        for event in ["PreModelRequest", "PermissionRequest", "Stop", "Interrupt"] {
            earlier.accept(Activity(turn: "t", event: event, time: 100))
            board.data.ingest(earlier)
            #expect(board.blocks().first?.items.map(\.id) == [first.id, other.id], "group order through \(event)")
            #expect(
                board.blocks(newestLast: true).first?.items.map(\.id) == [other.id, first.id],
                "narrow group order through \(event)")
        }
        board.data.move([other.id], to: nil)
        #expect(board.blocks().map(\.id) == [group.id, other.id], "group placed by latest prompt")
        #expect(board.blocks(menu: true).map(\.id) == [first.id, other.id], "menu order")
        earlier.accept(Activity(turn: "t", event: "UserPromptSubmit", time: 101))
        board.data.ingest(earlier)
        #expect(board.blocks(menu: true).map(\.id) == [other.id, first.id], "follow-up moves thread first")
        #expect(
            board.blocks(newestLast: true).last?.id == other.id,
            "follow-up moves thread to the bottom of the narrow board")
        board.data.ingest(other)
        #expect(board.data.tasks[other.id]?.lastPromptAt == 101, "older history cannot undo a send")
        var finished = first
        finished.activity = Activity(turn: "new", event: "completed", time: 125)
        finished.accept(Activity(turn: "new", event: "Stop", time: 124, promptAt: 110))
        #expect(
            finished.lastPromptAt == 110 && finished.activity?.event == "completed", "coalesced hooks after completion")
        board.data.ingest(finished)
        #expect(board.blocks().first?.group == group, "newest group first")
        var missing = other
        missing.lastPromptAt = nil
        missing.updated = 200
        board.data.ingest(missing)
        #expect(board.blocks(menu: true).map(\.id) == [first.id, other.id], "missing prompt time on refresh")
        var tied = other
        tied.lastPromptAt = 110
        board.data.ingest(tied)
        #expect(board.blocks(menu: true).map(\.id) == [first.id, other.id].sorted(), "stable order for tied sends")
    }

    @Test func openedCheckmarks() {
        var recent = other
        #expect(recent.showCheck(at: 3609.99), "recent")
        #expect(!recent.showCheck(at: 3610), "one hour cutoff")
        board.now = 11
        board.data.ingest(recent)
        #expect(board.checkmark(recent) == .unopened, "green on completion")
        board.open(recent, using: { _ in false })
        #expect(!board.isCurrent(recent), "a failed open does not highlight a chat")
        #expect(board.checkmark(recent) == .unopened, "failed launch keeps check green")
        board.open(recent, using: { $0.absoluteString == "codex://threads/" + recent.id })
        #expect(board.checkmark(recent) == .opened, "gray after successful launch")
        var second = recent
        second.id = UUID().uuidString
        board.data.ingest(second)
        let pair = TaskBlock(group: nil, items: [recent, second])
        #expect(board.checkmark(pair) == .unopened, "one unseen response keeps group green")
        board.open(second, using: { _ in true })
        #expect(board.checkmark(pair) == .opened, "group turns gray after all are opened")
        var nextTurn = recent
        nextTurn.activity = Activity(turn: "2", event: "PreModelRequest", time: 11)
        board.data.ingest(nextTurn)
        board.open(nextTurn, at: 11, using: { _ in true })
        #expect(
            board.isCurrent(nextTurn) && !board.isCurrent(second),
            "highlight follows the last opened chat even while running")
        nextTurn.activity = Activity(turn: "2", event: "Stop", time: 12)
        board.ingest([nextTurn])
        board.now = 13
        #expect(board.checkmark(nextTurn) == .opened, "a running chat finishes gray while current")
        board.now = 3612
        #expect(board.checkmark(pair) == .hidden && board.checkmark(nextTurn) == .hidden, "both check colors expire")
        board.now = 13
        board.archive([recent.id])
        #expect(board.checkmark(recent) == .hidden, "dismissed")
        recent.activity = Activity(turn: "2", event: "unconfirmed", time: 11)
        recent.accept(Activity(turn: "2", event: "PreModelRequest", time: 12))
        #expect(recent.status(true, 13) == .running, "active despite missing end")
        recent.accept(Activity(turn: "2", event: "Stop", time: 14))
        #expect(recent.showCheck(at: 15), "stopped normally")
        board.online = false
        #expect(board.checkmark(second) == .hidden, "offline")
    }

    @Test func currentChatAndLiveEvents() throws {
        let recent = other
        var second = recent
        second.id = UUID().uuidString
        let events = root.appendingPathComponent("Events")
        try FileManager.default.createDirectory(at: events, withIntermediateDirectories: true)
        board.now = 50
        board.ingest([recent, second])
        board.open(recent, at: 7, using: { _ in true })
        board.ingest([second])
        #expect(board.isCurrent(recent), "replaying an already known timestamp cannot clear the highlight")
        board.open(recent, at: 12, using: { _ in true })
        var current = recent
        var elsewhere = second
        current.accept(.init(turn: "follow-up", event: "UserPromptSubmit", time: 13))
        board.ingest([current])
        elsewhere.accept(.init(turn: "old", event: "Stop", time: 14, promptAt: 11))
        board.ingest([elsewhere])
        board.open(elsewhere, at: 15, using: { _ in false })
        #expect(
            board.isCurrent(current) && !board.isCurrent(elsewhere),
            "same-chat sends, stale hooks and failed launches preserve the highlight")
        current.accept(.init(turn: "follow-up", event: "Stop", time: 16, promptAt: 13))
        board.ingest([current])
        #expect(
            board.checkmark(current) == .opened,
            "same-chat sends, delayed events and failed launches keep the current chat")
        #expect(board.checkmark(elsewhere) == .unopened, "background replies stay green")
        elsewhere.accept(.init(turn: "new", event: "UserPromptSubmit", time: 17))
        board.ingest([elsewhere])
        #expect(!board.isCurrent(current) && !board.isCurrent(elsewhere), "sending elsewhere clears the highlight")
        #expect(board.checkmark(current) == .opened, "sending elsewhere preserves earlier gray replies")
        current.accept(.init(turn: "later", event: "Stop", time: 19, promptAt: 18))
        elsewhere.accept(.init(turn: "new", event: "Stop", time: 20))
        board.ingest([current, elsewhere])
        #expect(
            board.checkmark(current) == .unopened && board.checkmark(elsewhere) == .unopened,
            "sending elsewhere clears focus without picking a new chat")

        board.open(current, at: 21, using: { _ in true })
        board.open(elsewhere, at: 22, using: { _ in true })
        current.activity = .init(turn: "background", event: "completed", time: 23)
        elsewhere.activity = .init(turn: "history", event: "completed", time: 24)
        board.ingest([current, elsewhere])
        #expect(
            board.checkmark(current) == .unopened && board.checkmark(elsewhere) == .opened,
            "only the last successful click gets gray history replies")
        current.accept(.init(turn: "another", event: "Stop", time: 27, promptAt: 25))
        elsewhere.activity = .init(turn: "late", event: "completed", time: 26)
        board.ingest([elsewhere, current])
        #expect(
            board.checkmark(elsewhere) == .unopened,
            "coalesced send clears focus before a later completion in the same batch")
        board.open(current, at: 28, using: { _ in true })
        current.activity = .init(turn: "early", event: "completed", time: 29)
        elsewhere.lastPromptAt = 30
        board.ingest([elsewhere, current])
        #expect(
            board.checkmark(current) == .opened, "a reply before a history-only send stays gray regardless of row order"
        )
        current.activity = .init(turn: "late", event: "completed", time: 31)
        board.ingest([current])
        #expect(board.checkmark(current) == .unopened, "history-only send cleared focus")
        board.open(current, at: 32, using: { _ in true })
        func writeHook(_ id: String, _ activity: Activity) throws {
            try JSONEncoder().encode(activity).write(to: events.appendingPathComponent(id + ".json"), options: .atomic)
        }
        let stamp = Date().timeIntervalSince1970
        try writeHook(current.id, .init(turn: "live", event: "Stop", time: stamp - 3, promptAt: stamp - 4))
        board.events()
        let live = try #require(board.data.tasks[current.id])
        #expect(
            live.activity?.turn == "live" && board.checkmark(live) == .opened,
            "a live completion finishes gray in the current chat")
        let relaunched = Desk(support: root)
        relaunched.online = true
        #expect(!relaunched.isCurrent(live), "relaunch clears the highlight")
        #expect(relaunched.checkmark(live) == .opened, "automatic gray checkmarks persist")
        var later = live
        later.accept(.init(turn: "later", event: "Stop", time: stamp - 2))
        relaunched.ingest([later])
        #expect(relaunched.checkmark(later) == .unopened, "the current chat resets on relaunch")
        let unknown = UUID().uuidString
        try writeHook(unknown, .init(turn: "new", event: "UserPromptSubmit", time: stamp - 2))
        board.events()
        #expect(board.isCurrent(live), "a hook alone cannot establish that the session is a chat")
        try writeHook(unknown, .init(turn: "new", event: "PreModelRequest", time: stamp, promptAt: stamp - 2))
        try writeHook(current.id, .init(turn: "after", event: "Stop", time: stamp - 1))
        board.events()
        let after = try #require(board.data.tasks[current.id])
        #expect(board.isCurrent(after) && board.data.tasks[unknown] == nil)
        #expect(after.activity?.turn == "after" && board.checkmark(after) == .opened,
            "background sessions cannot change which replies count as opened")
        #expect(board.pendingLookups.isEmpty, "new chats wait while both lists are closed")
        board.menuVisible = true
        #expect(board.pendingLookups[unknown] == 0)
        board.menuVisible = false
        #expect(board.pendingLookups.isEmpty, "closing before a scheduled lookup defers it again")
        board.data.notify = true
        #expect(board.pendingLookups.isEmpty, "ordinary hooks do not need a background lookup")
        try writeHook(unknown, .init(turn: "new", event: "PermissionRequest", time: stamp + 1, promptAt: stamp - 2))
        board.events()
        #expect(board.pendingLookups == [unknown: 0], "only the approval needs metadata for its alert")
        board.ingestHistory([])
        #expect(board.isCurrent(after), "an unsuccessful history lookup leaves the highlight alone")
        board.ingestHistory([Entry(id: unknown, title: "New", path: "/a", updated: stamp)])
        #expect(board.data.tasks[unknown]?.lastPromptAt == stamp - 2, "discovery applies the cached prompt")
        #expect(!board.isCurrent(after), "a confirmed new chat clears the highlight")
        #expect(board.checkmark(after) == .unopened, "the send preceded the reply even though discovery came later")
    }

    @Test func delayedDiscoveryRespectsLaterClicks() throws {
        let stamp = Date.now.timeIntervalSince1970
        let events = root.appendingPathComponent("Events")
        try FileManager.default.createDirectory(at: events, withIntermediateDirectories: true)
        board.ingest([other])
        board.open(other, at: stamp - 5, using: { _ in true })
        let chat = Entry(id: UUID().uuidString, title: "New", path: "/a", updated: stamp)
        let hook = Activity(turn: "new", event: "Interrupt", time: stamp, promptAt: stamp - 3)
        try JSONEncoder().encode(hook).write(to: events.appendingPathComponent(chat.id + ".json"))
        board.events()
        #expect(board.isCurrent(other), "an interrupted session with a prompt isn't enough to clear the highlight")
        board.open(other, at: stamp - 1, using: { _ in true })
        board.ingestHistory([chat])
        #expect(board.isCurrent(other), "the click came after the send but before discovery")
    }

    @Test func approvalDeadline() throws {
        board.tick()
        #expect(board.pulse == nil, "no idle wakeups")
        var waiting = other
        let time = Date().timeIntervalSince1970
        waiting.activity = Activity(turn: "pending", event: "PermissionRequest", time: time)
        board.data.ingest(waiting)
        board.tick()
        let pulse = try #require(board.pulse)
        #expect(abs(pulse.fireDate.timeIntervalSince1970 - time - Activity.approvalDelay) < 0.5)
    }

    @Test func computerUseDeadline() throws {
        let time = Date.now.timeIntervalSince1970
        var entry = other
        entry.activity = Activity(turn: "live", event: "PreModelRequest", time: time - 2)
        board.ingest([entry])
        let ready = time + Activity.approvalDelay
        board.pendingRequests[entry.id] = PendingRequests(turn: "live", question: false, reviewAt: ready)
        let pulse = try #require(board.pulse)
        #expect(abs(pulse.fireDate.timeIntervalSince1970 - ready) < 0.5)
        #expect(board.phase(entry) == .running)
        board.now = ready
        #expect(board.phase(entry) == .attention)
        #expect(board.summary(TaskBlock(items: [other, entry])) == .attention)
        board.pendingRequests[entry.id] = nil
        #expect(board.phase(entry) == .running)
        #expect(!pulse.isValid)
    }

    @Test func questionScopeAndPriority() {
        var run = other, alert = other
        run.activity = Activity(turn: "c", event: "UserPromptSubmit", time: 80)
        alert.id = "alert"
        alert.activity = Activity(turn: "a", event: "PermissionRequest", time: 85)
        board.ingest([run, alert])
        board.sessionFiles = [run.id: root.appending(path: "one.jsonl"), alert.id: root.appending(path: "two.jsonl")]
        #expect(board.summary(TaskBlock(items: [run, alert])) == .attention)
        func turns(menu: Bool = false) -> [String:String] {
            board.activeTurns(in: board.blocks(menu: menu), menu: menu).mapValues(\.turn)
        }
        #expect(turns().isEmpty)
        board.boardVisible = true
        #expect(turns() == [run.id: "c", alert.id: "a"])
        board.archive([alert.id])
        #expect(turns() == [run.id: "c"])
        board.search.text = "other project"
        #expect(turns().isEmpty)
        board.menuVisible = true
        #expect(turns(menu: true) == [run.id: "c"])
        board.data.hidden = ["B"]
        #expect(turns(menu: true).isEmpty)
    }

    @Test func groupArchivingAndFollowups() {
        board.now = 4000
        var active = Entry(id: UUID().uuidString, title: "Active", path: "/a", updated: 3850)
        active.accept(Activity(turn: "live", event: "UserPromptSubmit", time: 3850))
        board.data.ingest(active)
        board.data.ingest(other)
        let group = Folder(name: "Pair")
        board.data.groups = [group]
        board.data.move([active.id, other.id], to: group.id)
        board.search.text = other.title
        #expect(board.blocks().first?.archived == false, "search preserves a recent group's section")
        board.search.text = ""
        board.selection = [active.id]
        board.archive([active.id, "missing"])
        #expect(
            board.selection.isEmpty && board.data.done == [active.id: "live"],
            "archive only known rows and clear selection")
        #expect(board.data.membership[active.id] == group.id, "archive preserves group")
        #expect(
            board.blocks().count == 1 && board.blocks()[0].items.count == 2 && board.blocks()[0].archived,
            "manual and idle threads share Older")
        #expect(board.blocks(menu: true).first?.archived == true, "menu uses the same section")
        board.selected = "done"
        #expect(
            board.blocks().flatMap { $0.items.map(\.id) } == [active.id, other.id],
            "Archive matches Older in send order")
        board.restore([other.id])
        board.selected = "all"
        #expect(
            board.blocks().map(\.archived) == [false, true] && Set(board.blocks().map(\.id)).count == 2,
            "split a group across sections")
        board.archive([active.id, other.id])
        #expect(board.data.done.count == 2, "archive a selection")
        #expect(Desk(support: root).data == board.data, "saved groups and archive survive relaunch")
        active.accept(Activity(turn: "live", event: "PreModelRequest", time: 3980, promptAt: 3850))
        board.data.ingest(active)
        #expect(board.data.done[active.id] != nil, "later activity with the old send time stays archived")
        active.accept(Activity(turn: "live", event: "UserPromptSubmit", time: 3990))
        board.data.ingest(active)
        #expect(
            board.data.done[active.id] == nil && board.blocks().first?.archived == false, "same-turn follow-up restores"
        )
        board.archive([active.id])
        active.accept(Activity(turn: "live", event: "Stop", time: 3999, promptAt: 3995))
        board.data.ingest(active)
        #expect(board.data.done[active.id] == nil, "follow-up preserved across coalesced hooks restores")
        board.data.membership = [:]
        var history = other
        history.lastPromptAt = 3998
        board.data.ingest(history)
        #expect(
            board.data.done.isEmpty && board.blocks().allSatisfy { !$0.archived },
            "history-only send restores even with stale status")
        board.archive([active.id, other.id])
        board.restore([active.id, other.id])
        #expect(board.data.done.isEmpty && board.blocks().allSatisfy { !$0.archived }, "restore a selection")
    }

    @Test func undoArchiveReversesOneActionAtATime() {
        let a = Entry(id: "a", title: "A", path: "/a", updated: 60)
        let b = Entry(id: "b", title: "B", path: "/b", updated: 80)
        board.ingest([a, b, other])
        #expect(!board.canUndoArchive)
        board.archive([other.id])
        board.archive([a.id, b.id, other.id, "missing"])
        board.archive([a.id, "missing"])
        #expect(board.canUndoArchive)
        #expect(!Desk(support: root).canUndoArchive, "Undo history belongs to this session")

        board.data.aliases[a.id] = "Renamed"
        board.undoArchive()
        #expect(board.data.done == [other.id: "1"])
        #expect(board.title(a) == "Renamed")
        #expect(Desk(support: root).data == board.data)
        #expect(board.canUndoArchive)

        board.undoArchive()
        #expect(board.data.done.isEmpty && !board.canUndoArchive)
        #expect(board.data.restoredAt == nil, "Undo does not grant a new hour")
    }

    @Test func undoArchiveKeepsPriorDeadlinesAndSkipsRestoredChats() {
        board.now = 5000
        let recent = Entry(id: "recent", title: "Recent", path: "/a", updated: 4900)
        var active = Entry(id: "active", title: "Active", path: "/b", updated: 4900)
        board.ingest([other, recent, active])
        board.restore([other.id], resetAt: 1401)
        board.archive([other.id, recent.id])
        board.restore([recent.id], resetAt: 4990)
        board.archive([active.id])
        active.lastPromptAt = 4999
        board.ingest([active])

        board.undoArchive()
        #expect(!board.canUndoArchive && board.data.done.isEmpty)
        #expect(board.data.restoredAt == [other.id: 1401, recent.id: 4990])
        #expect(board.data.tasks[active.id]?.lastPromptAt == 4999)
        #expect(board.blocks().allSatisfy { !$0.archived })
        board.now = 5001
        #expect(board.blocks().filter(\.archived).flatMap(\.items) == [other])
    }

    @Test func archiveSpaceWithoutStatusBadge() {
        _ = NSApplication.shared
        let chat = Entry(id: Entry.chatPrefix + "sample", title: other.title, path: "", updated: board.now)
        for compact in [false, true] {
            func width(_ entry: Entry) -> CGFloat {
                let row = ChatRowButton(d: board, entry: entry, archived: false, compact: compact, action: {}) {
                    Text(entry.title)
                }
                return NSHostingView(rootView: row).fittingSize.width
            }
            #expect(width(chat) == width(other), "Chats without a badge still need room for the archive button")
        }
    }

    @Test func narrowRowDragArea() throws {
        _ = NSApplication.shared
        var active = other
        active.activity = Activity(turn: "live", event: "UserPromptSubmit", time: board.now)
        board.data.ingest(active)
        let row = MainView(d: board).row(active, true, TaskBlock(items: [active]))
        let host = NSHostingView(rootView: row)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 42),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        // The title, padding between columns and running indicator should all start a drag.
        for x in [20, 155, 280] {
            let hit = try #require(host.hitTest(NSPoint(x: x, y: 21)))
            let draggable = hit !== host && hit is NSDraggingSource && hit.acceptsFirstMouse(for: nil)
            #expect(draggable, "Drag from x = \(x) even when the board isn't focused")
        }
    }

    @Test func chatDragTypes() throws {
        let current = NSPasteboard.PasteboardType(TaskDrop.current.identifier)
        let restorable = NSPasteboard.PasteboardType(TaskDrop.restorable.identifier)
        let recent = Entry(id: UUID().uuidString, title: "Recent", path: "/a", updated: Date.now.timeIntervalSince1970)
        board.data.ingest(recent)
        board.data.ingest(other)
        let ids = Set([recent.id, other.id])
        let item = TaskDrop.pasteboardItem(ids, archived: false, desk: board)
        let text = try #require(item.string(forType: .string))
        #expect(Set(text.components(separatedBy: ",")) == ids)
        #expect(item.data(forType: current) == Data(text.utf8))
        #expect(!item.types.contains(restorable))

        board.archive(ids)
        let undo = TaskDrop.pasteboardItem([recent.id], archived: true, desk: board)
        #expect(undo.types.contains(restorable) && !undo.types.contains(current))
        let expired = TaskDrop.pasteboardItem([other.id], archived: true, desk: board)
        #expect(expired.types == [.string])
    }

    @Test func archiveSelectionAndDrag() {
        board.now = 5000
        let recent = Entry(id: UUID().uuidString, title: "Recent", path: "/a", updated: 1401, lastPromptAt: 1401)
        let expired = Entry(id: UUID().uuidString, title: "Expired", path: "/b", updated: 1400, lastPromptAt: 1400)
        let newer = Entry(id: UUID().uuidString, title: "Newer", path: "/c", updated: 4700, lastPromptAt: 4700)
        for item in [recent, expired, newer] { board.data.ingest(item) }
        let group = Folder(name: "Test")
        board.data.groups = [group]
        board.data.move([recent.id], to: group.id)
        board.selection = [recent.id, expired.id, newer.id]
        #expect(board.archivableSelection == [recent.id, newer.id], "archive shortcut skips automatically aged rows")
        board.archive(board.archivableSelection)
        #expect(board.archivableSelection.isEmpty && board.data.done.count == 2, "archive shortcut only applies once")
        #expect(board.blocks().allSatisfy { $0.archived }, "last recent thread can be archived")
        #expect(board.canDragBack(recent.id, at: 5000), "eligible just before timeout")
        #expect(!board.canDragBack(recent.id, at: 5001), "ineligible at timeout")
        #expect(!board.canDragBack(expired.id, at: 5000), "automatic archive cannot be dragged back")
        board.selection = [recent.id, newer.id, expired.id]
        board.dragBack(board.selection, at: 5000)
        #expect(board.data.done.isEmpty && board.selection == [expired.id], "multi-drag restores only eligible threads")
        #expect(
            board.data.membership[recent.id] == group.id && board.data.restoredAt == nil,
            "drag preserves group and original timer")
        #expect(
            board.blocks().map { $0.items[0].id } == [newer.id, recent.id, expired.id], "drag preserves send order")
        #expect(
            board.blocks(newestLast: true).map { $0.items[0].id } == [expired.id, recent.id, newer.id],
            "narrow board places Older above recent threads after a drag")
        board.now = 5001
        #expect(board.blocks().filter(\.archived).count == 2, "restored thread ages out on its original deadline")
        board.archive([recent.id])
        board.dragBack([recent.id, "missing", newer.id], at: 5001)
        #expect(
            board.data.done[recent.id] != nil && board.data.restoredAt == nil,
            "expired, unknown and already active rows are untouched")
        board.selection = [newer.id]
        board.selected = "done"
        #expect(board.archivableSelection.isEmpty, "no archive shortcut in Archive")
        board.selected = "settings"
        #expect(board.archivableSelection.isEmpty, "no archive shortcut in Settings")
        board.selected = "all"
        #expect(board.archivableSelection == [newer.id], "single-selection archive shortcut")
    }
}
