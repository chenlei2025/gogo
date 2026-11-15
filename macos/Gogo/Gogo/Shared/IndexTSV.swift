import Foundation

/// Compact TSV index produced by `gogo-scan -mode index -out …`.
/// Line: path \t name \t ext \t is_dir \t size \t mod_time
enum IndexTSV {
    static func load(from url: URL) throws -> [FileEntry] {
        try Task.checkCancellation()
        let data = try Data(contentsOf: url, options: [.mappedIfSafe])
        guard !data.isEmpty else { return [] }

        var out: [FileEntry] = []
        out.reserveCapacity(min(data.count / 56, 1_000_000))

        try data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            let end = base + raw.count
            var lineStart = base

            while lineStart < end {
                if out.count % 256 == 0 { try Task.checkCancellation() }
                var p = lineStart
                while p < end && p.pointee != 10 { p += 1 } // \n
                let lineEnd = p
                if lineEnd > lineStart {
                    var trimEnd = lineEnd
                    if trimEnd > lineStart && (trimEnd - 1).pointee == 13 {
                        trimEnd -= 1
                    }
                    if let entry = parseLine(lineStart, trimEnd) {
                        out.append(entry)
                    }
                }
                lineStart = p < end ? p + 1 : end
            }
        }
        return out
    }

    private static func parseLine(_ start: UnsafePointer<UInt8>, _ end: UnsafePointer<UInt8>) -> FileEntry? {
        var tabs: [UnsafePointer<UInt8>] = []
        tabs.reserveCapacity(5)
        var p = start
        while p < end {
            if p.pointee == 9 {
                tabs.append(p)
                if tabs.count == 5 { break }
            }
            p += 1
        }
        guard tabs.count >= 3 else { return nil }

        let path = decode(start, tabs[0])
        let name = decode(tabs[0] + 1, tabs[1])
        let ext = decode(tabs[1] + 1, tabs[2])
        let isDirFieldEnd = tabs.count > 3 ? tabs[3] : end
        let isDir = parseInt(tabs[2] + 1, isDirFieldEnd) == 1

        var size: Int64 = 0
        var mod: Int64 = 0
        if tabs.count >= 5 {
            size = parseInt(tabs[3] + 1, tabs[4])
            mod = parseInt(tabs[4] + 1, end)
        } else if tabs.count == 4 {
            // Legacy 4-field lines without size/mtime.
            _ = tabs
        }

        return FileEntry(
            path: path, name: name, ext: ext, size: size, modTime: mod,
            isDir: isDir, category: nil, hash: nil, score: nil, match: nil
        )
    }

    private static func decode(_ start: UnsafePointer<UInt8>, _ end: UnsafePointer<UInt8>) -> String {
        String(decoding: UnsafeBufferPointer(start: start, count: end - start), as: UTF8.self)
    }

    private static func parseInt(_ start: UnsafePointer<UInt8>, _ end: UnsafePointer<UInt8>) -> Int64 {
        var n: Int64 = 0
        var p = start
        var neg = false
        if p < end && p.pointee == 45 { // '-'
            neg = true
            p += 1
        }
        while p < end {
            let c = p.pointee
            if c < 48 || c > 57 { break }
            n = n * 10 + Int64(c - 48)
            p += 1
        }
        return neg ? -n : n
    }
}
