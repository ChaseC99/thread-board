import Foundation

// Read bounded LevelDB snapshots without opening or locking Claude's databases.
// Sequence numbers order writes across journal rotation and compacted tables.
enum ClaudeStorage {
    typealias Record = (sequence: UInt64, value: Data)
    private static let blockSize = 32 * 1024

    static func read(in directory: URL, includeTables: Bool = true, matching: (Data) -> Bool) -> [Data: Record] {
        let files = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        let sources = (files ?? []).filter {
            ($0.pathExtension == "log" || (includeTables && $0.pathExtension == "ldb"))
                && UInt64($0.deletingPathExtension().lastPathComponent) != nil
        }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedDescending }
        var records = [Data: Record]()
        func collect(_ key: Data, _ sequence: UInt64, _ value: Data) {
            guard matching(key), sequence >= (records[key]?.sequence ?? 0) else { return }
            records[key] = (sequence, value)
        }
        let logs = sources.filter { $0.pathExtension == "log" }.prefix(2)
        let tables = sources.filter { $0.pathExtension == "ldb" }.prefix(2)
        let limit = 4 * 1024 * 1024
        for url in (logs + tables).reversed() {
            guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  info.isRegularFile == true, info.isSymbolicLink != true,
                  let file = try? FileHandle(forReadingFrom: url) else { continue }
            defer { try? file.close() }
            guard let size = try? file.seekToEnd() else { continue }
            if url.pathExtension == "ldb" {
                guard size <= limit, (try? file.seek(toOffset: 0)) != nil,
                      let data = try? file.read(upToCount: limit) else { continue }
                ClaudeTable.scan(in: data, visit: collect)
            } else {
                let offset = (size - min(size, UInt64(limit))) / UInt64(blockSize) * UInt64(blockSize)
                guard (try? file.seek(toOffset: offset)) != nil,
                      let data = try? file.read(upToCount: limit + blockSize) else { continue }
                scanLog(data, visit: collect)
            }
        }
        return records
    }

    // LevelDB splits a write batch across 32 KiB blocks. Never interpret a
    // partial final write or the continuation of a record before our read.
    private static func scanLog(_ data: Data, visit: (Data, UInt64, Data) -> Void) {
        var partial: Data?
        var offset = 0
        while offset + 7 <= data.count {
            let remaining = blockSize - offset % blockSize
            if remaining < 7 { offset += remaining; continue }
            let size = Int(data[offset + 4]) | Int(data[offset + 5]) << 8
            let type = data[offset + 6]
            guard size + 7 <= remaining, type != 0 else {
                partial = nil
                offset += remaining
                continue
            }
            let end = offset + 7 + size
            guard end <= data.count else { break }
            let fragment = data[(offset + 7)..<end]
            offset = end
            switch type {
            case 1: partial = fragment                     // full
            case 2: partial = fragment; continue           // first
            case 3: partial?.append(fragment); continue    // middle
            case 4: partial?.append(fragment)              // last
            default: partial = nil
            }
            if let batch = partial { scanBatch(batch, visit: visit) }
            partial = nil
        }
    }

    private static func scanBatch(_ batch: Data, visit: (Data, UInt64, Data) -> Void) {
        guard batch.count >= 12 else { return }
        let sequence = batch.withUnsafeBytes { UInt64(littleEndian: $0.loadUnaligned(as: UInt64.self)) }
        let count = batch.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: 8, as: UInt32.self)) }
        guard sequence < 1 << 56 else { return }
        var bytes = batch.dropFirst(12)
        var writes = [(Data, Data)]()
        for _ in 0..<count {
            guard let tag = bytes.popFirst(), tag <= 1, let key = field(&bytes) else { return }
            let payload = tag == 1 ? field(&bytes) : Data()
            guard let payload else { return }
            writes.append((key, payload))
        }
        guard bytes.isEmpty else { return }
        for (index, write) in writes.enumerated() { visit(write.0, sequence + UInt64(index), write.1) }
    }

    private static func field(_ bytes: inout Data) -> Data? {
        guard let length = bytes.readVarint(), length <= bytes.count else { return nil }
        defer { bytes = bytes.dropFirst(length) }
        return bytes.prefix(length)
    }
}
