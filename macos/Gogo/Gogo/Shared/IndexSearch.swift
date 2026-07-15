import Foundation

/// In-memory Everything-style filter over a prebuilt file index.
enum IndexSearch {
    static func filter(
        index: [FileEntry],
        query: String,
        limit: Int,
        exclusions: SearchFilter = .default
    ) -> [FileEntry] {
        let raw = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let q = raw.lowercased()
        let cap = limit > 0 ? limit : 1000

        if q.isEmpty {
            var out: [FileEntry] = []
            out.reserveCapacity(min(index.count, cap))
            for f in index where exclusions.allows(f) {
                out.append(f)
                if out.count >= cap { break }
            }
            return out
        }

        let extQ = normalizeExt(q)
        let extOnly = raw.hasPrefix(".") || raw.hasPrefix("*.")

        var matched: [FileEntry] = []
        matched.reserveCapacity(min(512, cap))

        for f in index {
            guard exclusions.allows(f) else { continue }

            var best: Double = 0
            var kind = ""

            if let ext = extQ, !f.isDir, f.ext == ext {
                best = 96
                kind = "ext"
            }

            if extOnly {
                if best > 0 {
                    matched.append(annotated(f, score: best, match: kind))
                }
                continue
            }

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

            if let ext = extQ, !f.isDir, f.ext == ext, best < 96 {
                best = 96
                kind = "ext"
            }

            if best > 0 {
                matched.append(annotated(f, score: best, match: kind))
            }
        }

        matched.sort {
            if ($0.score ?? 0) != ($1.score ?? 0) {
                return ($0.score ?? 0) > ($1.score ?? 0)
            }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        return Array(matched.prefix(cap))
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
