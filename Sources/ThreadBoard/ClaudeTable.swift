import Foundation

extension Data {
    // All the lengths and offsets we accept fit in 32 bits.
    mutating func readVarint() -> Int? {
        var result = 0
        for shift in stride(from: 0, through: 28, by: 7) {
            guard let byte = popFirst() else { return nil }
            result |= Int(byte & 127) << shift
            if byte < 128 { return result }
        }
        return nil
    }
}

enum ClaudeTable {
    static func scan(in data: Data, visit: (Data, UInt64, Data) -> Void) {
        guard data.count >= 48, data.suffix(8).elementsEqual([0x57,0xfb,0x80,0x8b,0x24,0x75,0x47,0xdb])
        else { return }
        var footer = data.suffix(48)
        guard footer.readVarint() != nil, footer.readVarint() != nil,
              let index = block(in: data, handle: footer) else { return }
        var previousEnd = 0
        entries(index) { _, handle in
            var cursor = handle
            guard let start = cursor.readVarint(), let size = cursor.readVarint(), start >= previousEnd,
                  let bytes = block(in: data, handle: handle) else { return }
            previousEnd = start + size + 5
            entries(bytes) { key, payload in
                // Internal keys end in a one-byte operation and seven-byte sequence.
                guard key.count > 8 else { return }
                let tag = key.suffix(8).withUnsafeBytes { UInt64(littleEndian: $0.loadUnaligned(as: UInt64.self)) }
                visit(key.dropLast(8), tag >> 8, tag & 255 == 1 ? payload : Data())
            }
        }
    }

    private static func block(in table: Data, handle: Data) -> Data? {
        var cursor = handle
        guard let start = cursor.readVarint(), let size = cursor.readVarint(),
              start + size + 5 <= table.count else { return nil }
        let bytes = table[start..<(start + size)]
        switch table[start + size] {
        case 0: return bytes
        case 1: return unpackSnappy(bytes)
        default: return nil
        }
    }

    private static func entries(_ block: Data, visit: (Data, Data) -> Void) {
        guard block.count >= 4 else { return }
        let restarts = block.suffix(4).withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self)) }
        let trailer = 4 + Int(restarts) * 4
        guard trailer <= block.count else { return }
        var input = block.dropLast(trailer)
        var key = Data()
        while !input.isEmpty {
            guard let shared = input.readVarint(), let fresh = input.readVarint(), let length = input.readVarint(),
                  shared <= key.count, shared + fresh <= 4096, fresh + length <= input.count else { return }
            key = key.prefix(shared)
            key.append(input.prefix(fresh))
            input = input.dropFirst(fresh)
            visit(key, input.prefix(length))
            input = input.dropFirst(length)
        }
    }

    // Raw Snappy blocks use literals and overlapping back-references. Keep
    // the output bounded even for a truncated or malformed cache file.
    static func unpackSnappy(_ bytes: Data, limit: Int = 1024 * 1024) -> Data? {
        var input = bytes
        guard let size = input.readVarint(), size <= limit else { return nil }
        var output = [UInt8]()
        output.reserveCapacity(size)
        func littleEndian(_ count: Int) -> Int? {
            guard count <= input.count else { return nil }
            defer { input = input.dropFirst(count) }
            return input.prefix(count).reversed().reduce(0) { ($0 << 8) | Int($1) }
        }
        while let byte = input.popFirst() {
            let type = byte & 3
            let n = Int(byte >> 2)
            if type == 0 {
                guard let last = n < 60 ? n : littleEndian(n - 59),
                      last < input.count, last < size - output.count else { return nil }
                output.append(contentsOf: input.prefix(last + 1))
                input = input.dropFirst(last + 1)
            } else {
                guard let low = littleEndian(1 << (type - 1)) else { return nil }
                let distance = type == 1 ? ((n >> 3) << 8) + low : low
                let length = type == 1 ? (n & 7) + 4 : n + 1
                guard distance > 0, distance <= output.count, length <= size - output.count else { return nil }
                for _ in 0..<length { output.append(output[output.count - distance]) }
            }
        }
        return output.count == size ? Data(output) : nil
    }
}
