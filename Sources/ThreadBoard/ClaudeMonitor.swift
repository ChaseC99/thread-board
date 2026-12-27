import CoreServices
import Foundation

// FSEvents covers nested account folders, in-place writes and atomic replacements
// without keeping a file descriptor open per chat. No timer or CLI process.
@MainActor
final class ClaudeMonitor {
    private let feed: ClaudeFeed
    private let receive: (ClaudeSnapshot) -> Void
    private var stream: FSEventStreamRef?
    private var exits = [Int32: DispatchSourceProcess]()
    private var reading = false
    private var pending = Set<ClaudeFeed.Source>()

    init(feed: ClaudeFeed = ClaudeFeed(), receive: @escaping (ClaudeSnapshot) -> Void) {
        self.feed = feed
        self.receive = receive
    }

    func start(latency: TimeInterval = 0.2) {
        guard stream == nil else { return }
        let paths = [feed.history.path, feed.sessions.path, feed.navigation.path, feed.messages.path]
        var context = FSEventStreamContext()
        context.info = Unmanaged.passUnretained(self).toOpaque()
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info else { return }
            let monitor = Unmanaged<ClaudeMonitor>.fromOpaque(info).takeUnretainedValue()
            MainActor.assumeIsolated {
                let names = paths.assumingMemoryBound(to: UnsafePointer<CChar>.self)
                var changes = Set<ClaudeFeed.Source>()
                for i in 0..<count {
                    if flags[i] & UInt32(kFSEventStreamEventFlagMustScanSubDirs) != 0 {
                        monitor.refresh()
                        return
                    }
                    let path = String(cString: names[i])
                    if path.hasPrefix(monitor.feed.messages.path) {
                        if path.hasSuffix(".ldb") { monitor.refresh(); return }
                        if path.hasSuffix(".log") || path == monitor.feed.messages.path { changes.insert(.messages) }
                    } else if path.hasPrefix(monitor.feed.navigation.path) {
                        if path.hasSuffix(".ldb") { monitor.refresh(); return }
                        if path.hasSuffix(".log") || path == monitor.feed.navigation.path { changes.insert(.navigation) }
                    } else if path.hasPrefix(monitor.feed.sessions.path) {
                        changes.insert(.sessions)
                    } else if path.hasPrefix(monitor.feed.history.path) {
                        changes.insert(.history)
                    } else {
                        // FSEvents can report a different spelling for a
                        // symlinked root (for example /var and /private/var).
                        monitor.refresh()
                        return
                    }
                }
                if !changes.isEmpty { monitor.refresh(changes) }
            }
        }
        if let source = FSEventStreamCreate(
            nil, callback, &context, paths as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            latency, FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents)) {
            FSEventStreamSetDispatchQueue(source, .main)
            if FSEventStreamStart(source) {
                stream = source
            } else {
                FSEventStreamInvalidate(source)
                FSEventStreamRelease(source)
            }
        }
        refresh()
    }

    func refresh(_ changes: Set<ClaudeFeed.Source> = Set(ClaudeFeed.Source.allCases)) {
        if reading {
            pending.formUnion(changes)
            return
        }
        reading = true
        Task(priority: .utility) { [weak self, feed] in
            var snapshot = await feed.read(changes)
            guard let self else { return }
            // A crash can leave a busy session file behind. A cancelled
            // source marks an exit even before the OS reaps the process.
            snapshot.processes = snapshot.processes.filter { self.exits[$0.value.pid]?.isCancelled != true }
            watchExits(snapshot)
            receive(snapshot)
            reading = false
            if !pending.isEmpty {
                let next = pending
                pending.removeAll()
                refresh(next)
            }
        }
    }

    private func watchExits(_ snapshot: ClaudeSnapshot) {
        let active = Set(snapshot.processes.values.compactMap { $0.phase == nil ? nil : $0.pid })
        for (pid, source) in exits where !active.contains(pid) {
            source.cancel()
            exits[pid] = nil
        }
        for pid in active where exits[pid] == nil {
            let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
            source.setEventHandler { [weak self] in
                self?.exits[pid]?.cancel()
                self?.refresh([.sessions])
            }
            exits[pid] = source
            source.resume()
        }
    }

    deinit {
        for source in exits.values { source.cancel() }
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }
}
