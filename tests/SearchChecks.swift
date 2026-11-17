import Foundation

@main
struct SearchChecks {
    static func entry(_ name: String, path: String? = nil, size: Int64 = 1, isDir: Bool = false) -> FileEntry {
        let ext = (name as NSString).pathExtension.lowercased()
        return FileEntry(
            path: path ?? "/fixtures/\(name)", name: name,
            ext: isDir || ext.isEmpty ? "" : ".\(ext)", size: size, modTime: size,
            isDir: isDir, category: nil, hash: nil, score: nil, match: nil
        )
    }

    static func fixture(_ count: Int) -> [FileEntry] {
        (0..<count).map { i in
            let n = (i * 7919) % count
            return entry("Report\(n).txt", path: "/fixtures/dir\(n % 100)/Report\(n).txt", size: Int64(n))
        }
    }

    static func reference(_ files: [FileEntry], query: String, limit: Int, filter: SearchFilter) -> [FileEntry] {
        let raw = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let q = raw.lowercased()
        if q.isEmpty {
            let allowed = files.filter { filter.allows($0) }
            return limit > 0 ? Array(allowed.prefix(limit)) : allowed
        }
        var ext = q
        if ext.hasPrefix("*.") { ext.removeFirst() }
        let extQuery: String?
        if ext.hasPrefix(".") {
            extQuery = ext.count > 1 ? ext : nil
        } else if ext.count <= 5 && ext.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "+" || $0 == "-" }) {
            extQuery = ".\(ext)"
        } else {
            extQuery = nil
        }
        let extOnly = raw.hasPrefix(".") || raw.hasPrefix("*.")
        let matches = files.compactMap { f -> FileEntry? in
            guard filter.allows(f) else { return nil }
            var score: Double = !f.isDir && f.ext == extQuery ? 96 : 0
            var match = score > 0 ? "ext" : ""
            if !extOnly {
                let name = f.name.lowercased()
                let nameScore: Double = name == q ? 100 : name.hasPrefix(q) ? 90 : name.contains(q) ? 70 : 0
                if nameScore > score {
                    score = nameScore
                    match = f.isDir ? "folder" : "name"
                }
            }
            guard score > 0 else { return nil }
            return FileEntry(
                path: f.path, name: f.name, ext: f.ext, size: f.size, modTime: f.modTime,
                isDir: f.isDir, category: f.category, hash: f.hash, score: score, match: match
            )
        }.sorted {
            if $0.score != $1.score { return ($0.score ?? 0) > ($1.score ?? 0) }
            return $0.path.localizedStandardCompare($1.path) == .orderedAscending
        }
        return limit > 0 ? Array(matches.prefix(limit)) : matches
    }

    static func main() async throws {
        if CommandLine.arguments.contains("--benchmark") {
            let files = fixture(100_000)
            for query in [".txt", "report", "Report99999", "missing"] {
                let start = Date()
                let found = try IndexSearch.filter(index: files, query: query, limit: 2000)
                let ms = Date().timeIntervalSince(start) * 1000
                precondition(found.count == (query == "missing" ? 0 : query == "Report99999" ? 1 : 2000))
                print("\(query): \(String(format: "%.1f", ms))ms, \(found.count) results")
                if query == ".txt" || query == "report" {
                    precondition(ms < 400, "Broad queries must finish within the 400ms local benchmark budget")
                }
            }
            return
        }
        #if APP_MODEL_CHECKS
        if CommandLine.arguments.contains("--index-benchmark") {
            try await checkAppModel()
            return
        }
        if CommandLine.arguments.contains("--scanner-benchmark") {
            try await checkSwiftIndex(fileCount: 10_000)
            return
        }
        #endif

        let files = fixture(1200) + [
            entry("TXT", isDir: true), entry("txt"), entry("mytxt"),
            entry("报告.txt"), entry("CAFÉ.txt"), entry("cafe\u{301}.txt"),
            entry("İstanbul.txt"), entry("😀.txt"), entry("large.zip", size: 60 * 1024 * 1024),
            entry("boundary.zip", size: 50 * 1024 * 1024),
            entry("Report1.txt", path: "/fixtures/dir1/report1.txt"),
        ]
        let filters = [
            SearchFilter.default,
            SearchFilter(excludeFolders: true),
            SearchFilter(excludeFiles: true),
            SearchFilter(excludedKinds: [.text]),
            SearchFilter(excludedExtensions: [".txt"]),
            SearchFilter(largeFileThreshold: .over50M),
        ]
        for query in ["", " ", "txt", ".txt", "*.TXT", "report", "Report1", "报告", "CAFÉ", "i", "😀", ".", "*.", "missing"] {
            for filter in filters {
                for limit in [0, -1, 1, 7, 2000] {
                    let actual = try IndexSearch.filter(index: files, query: query, limit: limit, exclusions: filter)
                    precondition(actual == reference(files, query: query, limit: limit, filter: filter),
                                 "Mismatch for \(query), limit \(limit), filter \(filter)")
                }
            }
        }
        for sort in ResultSort.allCases {
            for ascending in [true, false] {
                let expected = files.sorted { a, b in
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
                        if a.parentPath != b.parentPath {
                            return ascending ? a.parentPath < b.parentPath : a.parentPath > b.parentPath
                        }
                        return a.name < b.name
                    }
                }
                let actual = try IndexSearch.sortFiles(files, by: sort, ascending: ascending)
                precondition(actual == expected)
                let offsets = try IndexSearch.sortOffsets(files, by: sort, ascending: ascending)
                precondition(offsets.map { files[$0] } == expected)
            }
        }
        for query in ["report", "", ".txt", "missing"] {
            let cancelled = await Task.detached {
                withUnsafeCurrentTask { $0?.cancel() }
                do {
                    _ = try IndexSearch.filter(index: files, query: query, limit: 7)
                    return false
                } catch is CancellationError {
                    return true
                } catch {
                    fatalError("Unexpected error: \(error)")
                }
            }.value
            precondition(cancelled, "Superseded searches must stop instead of consuming CPU")
        }
        let cancelledSort = await Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            do {
                _ = try IndexSearch.sortFiles(files, by: .name, ascending: true)
                return false
            } catch is CancellationError {
                return true
            } catch {
                fatalError("Unexpected error: \(error)")
            }
        }.value
        precondition(cancelledSort)
        print("PASS: search ranking, stable ties, caps, Unicode, exclusions, size thresholds, sorting and cancellation")
        #if APP_MODEL_CHECKS
        try await checkAppModel()
        try await checkSwiftIndex(fileCount: 120)
        #endif
    }

    #if APP_MODEL_CHECKS
    static func checkSwiftIndex(fileCount: Int) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            do { try FileManager.default.removeItem(at: directory) }
            catch { fatalError("Scanner fixture cleanup failed: \(error)") }
        }
        let data = Data("fixture".utf8)
        for i in 0..<fileCount {
            try autoreleasepool {
                try data.write(to: directory.appendingPathComponent("Report\(i).txt"))
            }
        }
        let start = Date()
        let built = try await SwiftScanner.buildIndex(root: directory, maxDepth: 2)
        precondition(built.files.count == fileCount)
        precondition(built.files.allSatisfy { $0.size == data.count && $0.ext == ".txt" && !$0.isDir && $0.modTime > 0 })
        precondition(built.files == built.files.sorted {
            $0.path.localizedStandardCompare($1.path) == .orderedAscending
        })
        print("Swift index \(fileCount) files: \(Int(Date().timeIntervalSince(start) * 1000))ms")
    }

    @MainActor
    static func waitFor(_ message: String, until condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(10)
        while !condition() {
            precondition(Date() < deadline, message)
            try await Task.sleep(nanoseconds: 1_000_000)
        }
    }

    @MainActor
    static func checkAppModel() async throws {
        let defaults = UserDefaults.standard
        let arguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        var testArguments = arguments
        testArguments["gogo.searchFilter"] = try JSONEncoder().encode(SearchFilter.default)
        defaults.setVolatileDomain(testArguments, forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain) }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            do { try FileManager.default.removeItem(at: directory) }
            catch { fatalError("Test cleanup failed: \(error)") }
        }
        let store = try ResultStore(databaseURL: directory.appendingPathComponent("test.db"))
        let benchmarking = CommandLine.arguments.contains("--index-benchmark")
        let fileCount = benchmarking ? 100_000 : 20_000
        do {
            let files = fixture(fileCount)
            try store.replaceIndex(root: directory.path, files: files, elapsed: "fixture")
        }
        let start = Date()
        var lastTick = start
        var longestStall: TimeInterval = 0
        let model = AppModel(store: store, initialRoot: directory)
        try await waitFor("Initial cached results did not load") {
            let now = Date()
            longestStall = max(longestStall, now.timeIntervalSince(lastTick))
            lastTick = now
            return model.displayedRows.count == fileCount
        }
        print("Cached \(fileCount) rows: \(Int(Date().timeIntervalSince(start) * 1000))ms; main-actor stall: \(Int(longestStall * 1000))ms")
        precondition(longestStall < 0.1, "Index loading must not block the main actor for 100ms")
        if benchmarking { return }
        model.toggleSort(.path)
        precondition(model.isSorting, "Large sorts must not run inline on the main actor")
        model.query = "Report19999"
        await model.runSearch()
        try await waitFor("New query did not replace the old sort") {
            model.displayedRows.count == 1 && model.displayedRows[0].name == "Report19999.txt"
        }
        model.query = "report"
        await model.runSearch()
        try await waitFor("Keyword results must keep their 2000-row cap") { model.displayedRows.count == 2000 }
        model.toggleSort(.date)
        model.toggleSort(.size)
        try await waitFor("Latest sort did not finish") { !model.isSorting }
        guard let result = model.result else { fatalError("Search result missing") }
        let expected = try IndexSearch.sortFiles(result.flatFiles, by: .size, ascending: false)
        precondition((0..<model.displayedRows.count).map { model.displayedRows[$0] } == expected)

        model.query = ""
        await model.runSearch()
        model.clearCache()
        try await Task.sleep(nanoseconds: 100_000_000)
        precondition(model.displayedRows.count == 0 && model.result == nil && model.indexCount == 0,
                     "Cancelled work must not restore cleared results")
        precondition(model.errorMessage == nil)
        print("PASS: AppModel cached load, async sorting, rapid searches/sorts and clear-cache invalidation")
    }
    #endif
}
