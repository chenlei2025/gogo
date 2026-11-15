import Foundation

/// Phase 2 migration target: pure Swift reimplementation of the Go scanner.
struct SwiftScanner: Scanning {
    func scan(mode: ScanMode, root: URL, query: String, maxDepth: Int, limit: Int) async throws -> ScanResult {
        let start = Date()
        let files = try await Task.detached(priority: .userInitiated) {
            try Self.walk(root: root, maxDepth: maxDepth)
        }.value

        let matched = Self.searchName(files: files, query: query, limit: limit)
        return ScanResult(
            mode: mode.rawValue,
            root: root.path,
            count: matched.count,
            elapsed: Self.elapsed(since: start),
            files: matched,
            groups: nil,
            error: nil
        )
    }

    /// Build a full in-memory index (used on iOS; also a macOS Swift-engine fallback).
    static func buildIndex(root: URL, maxDepth: Int) async throws -> (files: [FileEntry], elapsed: String) {
        let start = Date()
        let worker = Task.detached(priority: .userInitiated) {
            var files = try walk(root: root, maxDepth: maxDepth)
            try IndexSearch.sortIndex(&files)
            return files
        }
        let files = try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
        return (files, elapsed(since: start))
    }

    private static let defaultExclude: Set<String> = [
        ".git", "node_modules", ".DerivedData", "Pods",
        ".Trash", "Library/Caches", ".build", "vendor",
    ]

    private static func walk(root: URL, maxDepth: Int) throws -> [FileEntry] {
        try Task.checkCancellation()
        let depthLimit = maxDepth > 0 ? maxDepth : 32
        var out: [FileEntry] = []
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey, .isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        while let item = enumerator.nextObject() as? URL {
            try Task.checkCancellation()
            let values = try item.resourceValues(forKeys: [
                .isDirectoryKey, .isRegularFileKey, .fileSizeKey, .contentModificationDateKey,
            ])
            let name = item.lastPathComponent
            let mod = Int64(values.contentModificationDate?.timeIntervalSince1970 ?? 0)

            if values.isDirectory == true {
                if defaultExclude.contains(name) {
                    enumerator.skipDescendants()
                    continue
                }
                out.append(FileEntry(
                    path: item.path, name: name, ext: "", size: 0, modTime: mod,
                    isDir: true, category: nil, hash: nil, score: nil, match: nil
                ))
                if enumerator.level >= depthLimit {
                    enumerator.skipDescendants()
                }
                continue
            }

            guard values.isRegularFile == true else { continue }
            let ext = (name as NSString).pathExtension
            let extDot = ext.isEmpty ? "" : ".\(ext.lowercased())"
            out.append(FileEntry(
                path: item.path, name: name, ext: extDot,
                size: Int64(values.fileSize ?? 0), modTime: mod,
                isDir: false, category: nil, hash: nil, score: nil, match: nil
            ))
        }
        return out
    }

    private static func searchName(files: [FileEntry], query: String, limit: Int) -> [FileEntry] {
        let raw = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let q = raw.lowercased()
        let cap = limit > 0 ? limit : 200

        // Empty query → entire directory
        if q.isEmpty {
            var all: [FileEntry] = []
            all.reserveCapacity(min(files.count, cap * 2))
            for f in files {
                let sized = fillSize(f)
                let kind = sized.isDir ? "folder" : "name"
                all.append(FileEntry(
                    path: sized.path, name: sized.name, ext: sized.ext, size: sized.size,
                    modTime: sized.modTime, isDir: sized.isDir, category: sized.category,
                    hash: sized.hash, score: 0, match: kind
                ))
            }
            all.sort {
                if $0.size != $1.size { return $0.size > $1.size }
                return $0.name < $1.name
            }
            return Array(all.prefix(cap))
        }

        let extQ = normalizeExtQuery(q)
        let extOnly = isExtOnlyQuery(raw)

        var matched: [FileEntry] = []
        for f in files {
            let (score, kind) = scoreEntry(f, q: q, extQ: extQ, extOnly: extOnly)
            guard score > 0 else { continue }
            let sized = fillSize(f)
            matched.append(FileEntry(
                path: sized.path, name: sized.name, ext: sized.ext, size: sized.size,
                modTime: sized.modTime, isDir: sized.isDir, category: sized.category,
                hash: sized.hash, score: score, match: kind
            ))
        }
        matched.sort {
            if $0.size != $1.size { return $0.size > $1.size }
            return $0.name < $1.name
        }
        return Array(matched.prefix(cap))
    }

    private static func fillSize(_ f: FileEntry) -> FileEntry {
        if f.isDir { return f }
        let values = try? URL(fileURLWithPath: f.path).resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let size = Int64(values?.fileSize ?? Int(f.size))
        let mod = Int64(values?.contentModificationDate?.timeIntervalSince1970 ?? TimeInterval(f.modTime))
        return FileEntry(
            path: f.path, name: f.name, ext: f.ext, size: size, modTime: mod,
            isDir: f.isDir, category: f.category, hash: f.hash, score: f.score, match: f.match
        )
    }

    private static func scoreEntry(_ f: FileEntry, q: String, extQ: String, extOnly: Bool) -> (Double, String) {
        var best: Double = 0
        var kind = ""

        if !f.isDir, !extQ.isEmpty, f.ext.caseInsensitiveCompare(extQ) == .orderedSame {
            best = 96
            kind = "ext"
        }

        if !extOnly || f.isDir {
            var nameScore = scoreName(f.name, q)
            if !f.isDir {
                let stem = (f.name as NSString).deletingPathExtension
                nameScore = max(nameScore, scoreName(stem, q))
            }
            if extOnly, q.hasPrefix(".") {
                let bare = String(q.dropFirst())
                nameScore = max(nameScore, scoreName(f.name, bare))
            }
            if nameScore > best {
                best = nameScore
                kind = f.isDir ? "folder" : "name"
            } else if nameScore > 0, kind.isEmpty {
                best = nameScore
                kind = f.isDir ? "folder" : "name"
            }
        }

        if extOnly, f.isDir {
            var bare = q
            if bare.hasPrefix("*.") { bare = String(bare.dropFirst()) }
            if bare.hasPrefix(".") { bare = String(bare.dropFirst()) }
            let s = scoreName(f.name, bare)
            if s > best {
                best = s
                kind = "folder"
            }
        }

        return (best, kind)
    }

    private static func normalizeExtQuery(_ q: String) -> String {
        var s = q.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s.hasPrefix("*.") { s = String(s.dropFirst()) }
        if s.hasPrefix(".") {
            return isLikelyExt(String(s.dropFirst())) ? s : ""
        }
        return isLikelyExt(s) ? ".\(s)" : ""
    }

    private static func isExtOnlyQuery(_ raw: String) -> Bool {
        let q = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.hasPrefix("*.") || q.hasPrefix(".") {
            return !normalizeExtQuery(q).isEmpty
        }
        return false
    }

    private static func isLikelyExt(_ s: String) -> Bool {
        guard !s.isEmpty, s.count <= 8 else { return false }
        let ok = s.unicodeScalars.allSatisfy {
            CharacterSet.alphanumerics.contains($0) || $0 == "+" || $0 == "-"
        }
        return ok && s.count <= 5
    }

    private static func scoreName(_ name: String, _ query: String) -> Double {
        let n = name.lowercased()
        if n == query { return 100 }
        if n.hasPrefix(query) { return 90 }
        if n.contains(query) { return 70 }
        return 0
    }

    private static func elapsed(since: Date) -> String {
        "\(Int(Date().timeIntervalSince(since) * 1000))ms"
    }
}
