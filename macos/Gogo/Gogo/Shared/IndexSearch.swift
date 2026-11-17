import Foundation

/// In-memory Everything-style filter over a prebuilt file index.
enum IndexSearch {
    static func filter(
        index: [FileEntry],
        query: String,
        limit: Int,
        exclusions: SearchFilter = .default
    ) throws -> [FileEntry] {
        try Task.checkCancellation()
        let raw = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let q = raw.lowercased()
        // limit <= 0 means no cap (show full filtered index).
        let unlimited = limit <= 0
        let cap = unlimited ? Int.max : limit

        if q.isEmpty {
            if exclusions.isActive == false, unlimited {
                return index
            }
            var out: [FileEntry] = []
            out.reserveCapacity(min(index.count, unlimited ? index.count : cap))
            for (offset, f) in index.enumerated() {
                if offset % 256 == 0 { try Task.checkCancellation() }
                guard exclusions.allows(f) else { continue }
                out.append(f)
                if !unlimited, out.count >= cap { break }
            }
            return out
        }

        let extQ = normalizeExt(q)
        let extOnly = raw.hasPrefix(".") || raw.hasPrefix("*.")

        var matched: [Candidate] = []
        matched.reserveCapacity(min(index.count, unlimited ? 512 : cap))

        func precedes(_ a: Candidate, _ b: Candidate) -> Bool {
            if a.score != b.score { return a.score > b.score }
            let order = index[a.offset].path.localizedStandardCompare(index[b.offset].path)
            return order == .orderedSame ? a.offset < b.offset : order == .orderedAscending
        }

        for (offset, f) in index.enumerated() {
            if offset % 256 == 0 { try Task.checkCancellation() }
            guard exclusions.allows(f) else { continue }

            var best: Double = 0
            var kind = ""

            if let ext = extQ, !f.isDir, f.ext == ext {
                best = 96
                kind = "ext"
            }

            if !extOnly {
                let nameLower = f.name.lowercased()
                var nameScore: Double = 0
                if nameLower == q {
                    nameScore = 100
                } else if nameLower.hasPrefix(q) {
                    nameScore = 90
                } else if nameLower.contains(q) {
                    nameScore = 70
                }

                if nameScore > best {
                    best = nameScore
                    kind = f.isDir ? "folder" : "name"
                }
            }

            guard best > 0 else { continue }
            let candidate = Candidate(offset: offset, score: best, match: kind)

            if unlimited {
                matched.append(candidate)
            } else if matched.count < cap {
                matched.append(candidate)
                // Worst candidate at the root; retain at most `cap` candidates.
                var child = matched.count - 1
                while child > 0 {
                    let parent = (child - 1) / 2
                    guard precedes(matched[parent], matched[child]) else { break }
                    matched.swapAt(parent, child)
                    child = parent
                }
            } else if precedes(candidate, matched[0]) {
                matched[0] = candidate
                var parent = 0
                while parent * 2 + 1 < matched.count {
                    var child = parent * 2 + 1
                    if child + 1 < matched.count, precedes(matched[child], matched[child + 1]) {
                        child += 1
                    }
                    guard precedes(matched[parent], matched[child]) else { break }
                    matched.swapAt(parent, child)
                    parent = child
                }
            }
        }

        try cancellableSort(&matched, by: precedes)
        return matched.map { annotated(index[$0.offset], score: $0.score, match: $0.match) }
    }

    private struct Candidate {
        let offset: Int
        let score: Double
        let match: String
    }

    static func sortIndex(_ files: inout [FileEntry]) throws {
        try cancellableSort(&files) {
            $0.path.localizedStandardCompare($1.path) == .orderedAscending
        }
    }

    static func sortFiles(_ files: [FileEntry], by sort: ResultSort, ascending: Bool) throws -> [FileEntry] {
        var result = files
        try cancellableSort(&result) { precedes($0, $1, by: sort, ascending: ascending) }
        return result
    }

    static func sortOffsets(_ files: [FileEntry], by sort: ResultSort, ascending: Bool) throws -> [Int] {
        var offsets = Array(files.indices)
        try cancellableSort(&offsets) {
            precedes(files[$0], files[$1], by: sort, ascending: ascending)
        }
        return offsets
    }

    private static func precedes(_ a: FileEntry, _ b: FileEntry, by sort: ResultSort, ascending: Bool) -> Bool {
        switch sort {
        case .size:
            if a.size != b.size { return ascending ? a.size < b.size : a.size > b.size }
            return a.path < b.path
        case .date:
            if a.modTime != b.modTime { return ascending ? a.modTime < b.modTime : a.modTime > b.modTime }
            return a.path < b.path
        case .name:
            let cmp = a.name.compare(b.name, options: [.caseInsensitive, .numeric])
            if cmp != .orderedSame {
                return ascending ? cmp == .orderedAscending : cmp == .orderedDescending
            }
            return a.path < b.path
        case .path:
            let ap = a.parentPath
            let bp = b.parentPath
            if ap != bp { return ascending ? ap < bp : ap > bp }
            return a.name < b.name
        }
    }

    private static func cancellableSort<T>(_ values: inout [T], by precedes: (T, T) -> Bool) throws {
        try Task.checkCancellation()
        var comparisons = 0
        try values.sort {
            comparisons += 1
            if comparisons % 1024 == 0 { try Task.checkCancellation() }
            return precedes($0, $1)
        }
        try Task.checkCancellation()
    }

    private static func annotated(_ f: FileEntry, score: Double, match: String) -> FileEntry {
        FileEntry(
            path: f.path, name: f.name, ext: f.ext, size: f.size, modTime: f.modTime,
            isDir: f.isDir, category: f.category, hash: f.hash, score: score, match: match
        )
    }

    private static func normalizeExt(_ q: String) -> String? {
        var s = q
        if s.hasPrefix("*.") { s = String(s.dropFirst()) }
        if s.hasPrefix(".") {
            return s.count > 1 ? s : nil
        }
        if s.count <= 5, s.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "+" || $0 == "-" }) {
            return ".\(s)"
        }
        return nil
    }
}
