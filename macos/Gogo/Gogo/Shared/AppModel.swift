import SwiftUI
#if os(macOS)
import AppKit
#endif

@MainActor
final class AppModel: ObservableObject {
    @Published var root: URL? {
        didSet {
            if let old = oldValue {
                old.stopAccessingSecurityScopedResource()
            }
            guard !suppressLive else { return }
            Task { await ensureIndexAndSearch(forceRebuild: true) }
        }
    }
    @Published var mode: ScanMode = .name {
        didSet {
            guard !suppressLive else { return }
            scheduleLiveSearch()
        }
    }
    @Published var query: String = "" {
        didSet {
            guard !suppressLive else { return }
            scheduleLiveSearch()
        }
    }
    @Published var isScanning = false
    @Published var isIndexing = false
    @Published var result: ScanResult?
    @Published var errorMessage: String?
    @Published var useSwiftEngine = !PlatformSupport.supportsGoScanner
    @Published var preferCache = true
    @Published var history: [CachedScan] = []
    @Published var statusNote: String?
    @Published var sort: ResultSort = .name
    @Published var sortAscending = true
    @Published var indexCount = 0
    @Published var filter: SearchFilter = SearchFilter.load() {
        didSet {
            filter.save()
            guard !suppressLive else { return }
            scheduleLiveSearch(force: true)
        }
    }
    /// iOS: present document picker.
    @Published var isPresentingFolderPicker = false

    #if os(macOS)
    private var goScanner = GoScanner()
    #endif
    private let swiftScanner = SwiftScanner()
    private let store = ResultStore.shared
    private var searchTask: Task<Void, Never>?
    private var scanGeneration = 0

    private var memoryIndex: [FileEntry] = []
    private var indexedRootPath: String?

    private let maxDepth = 20
    private let resultLimit = 1000
    private var suppressLive = false

    var scanner: any Scanning {
        #if os(macOS)
        useSwiftEngine ? swiftScanner : goScanner
        #else
        swiftScanner
        #endif
    }

    var engineName: String {
        #if os(macOS)
        useSwiftEngine ? "swift" : "go"
        #else
        "swift"
        #endif
    }

    var rootDisplayName: String {
        root?.lastPathComponent ?? "选择索引目录"
    }

    var rootPath: String {
        root?.path ?? "未选择"
    }

    var displayedFiles: [FileEntry] {
        guard let files = result?.flatFiles else { return [] }
        return sortFiles(files)
    }

    var databasePath: String {
        store.databaseURL.path
    }

    var hasIndex: Bool {
        indexedRootPath == root?.path && !memoryIndex.isEmpty
    }

    init() {
        refreshHistory()
        suppressLive = true
        root = PlatformSupport.defaultRoot
        suppressLive = false
        if root != nil {
            Task { await ensureIndexAndSearch(forceRebuild: false) }
        }
    }

    func pickFolder() {
        #if os(macOS)
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "选择"
        panel.message = "选择搜索范围（先建索引，之后即时搜索）"
        if panel.runModal() == .OK, let url = panel.url {
            root = url
        }
        #else
        isPresentingFolderPicker = true
        #endif
    }

    func applyPickedFolder(_ url: URL) {
        _ = url.startAccessingSecurityScopedResource()
        root = url
        isPresentingFolderPicker = false
    }

    func toggleSort(_ column: ResultSort) {
        if sort == column {
            sortAscending.toggle()
        } else {
            sort = column
            sortAscending = column != .size
        }
    }

    func scheduleLiveSearch(force: Bool = false) {
        searchTask?.cancel()
        let delay: UInt64 = force ? 20_000_000 : 50_000_000
        searchTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delay)
            guard !Task.isCancelled else { return }
            await self?.runSearch()
        }
    }

    func runScanNow(forceRefresh: Bool = false) {
        searchTask?.cancel()
        Task {
            if forceRefresh {
                await ensureIndexAndSearch(forceRebuild: true)
            } else {
                await runSearch()
            }
        }
    }

    func ensureIndexAndSearch(forceRebuild: Bool) async {
        guard let root else {
            errorMessage = "请先选择搜索目录"
            return
        }
        let path = root.path

        if !forceRebuild, indexedRootPath == path, !memoryIndex.isEmpty {
            await runSearch()
            return
        }

        if !forceRebuild {
            if let count = try? store.indexCount(root: path), count > 0,
               let loaded = try? store.loadIndex(root: path), !loaded.isEmpty {
                memoryIndex = loaded
                indexedRootPath = path
                indexCount = loaded.count
                statusNote = "索引 \(loaded.count)"
                await runSearch()
                return
            }
        }

        isIndexing = true
        isScanning = true
        errorMessage = nil
        statusNote = "正在建立索引…"
        defer {
            isIndexing = false
            isScanning = false
        }

        do {
            #if os(macOS)
            if !useSwiftEngine {
                let tmp = FileManager.default.temporaryDirectory
                    .appendingPathComponent("gogo-index-\(UUID().uuidString).tsv")
                let built = try await goScanner.buildIndex(
                    root: root,
                    maxDepth: maxDepth,
                    outPath: tmp.path
                )
                let loaded = try IndexTSV.load(from: tmp)
                try? FileManager.default.removeItem(at: tmp)
                applyIndex(loaded, path: path, elapsed: built.elapsed)
                await runSearch()
                return
            }
            #endif

            let built = try await SwiftScanner.buildIndex(root: root, maxDepth: maxDepth)
            applyIndex(built.files, path: path, elapsed: built.elapsed)
            await runSearch()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func applyIndex(_ loaded: [FileEntry], path: String, elapsed: String) {
        memoryIndex = loaded
        indexedRootPath = path
        indexCount = loaded.count
        statusNote = "索引 \(loaded.count) · \(elapsed)"
        let snapshot = loaded
        Task.detached(priority: .utility) {
            try? ResultStore.shared.replaceIndex(root: path, files: snapshot, elapsed: elapsed)
        }
    }

    func runSearch() async {
        guard let root else { return }
        scanGeneration += 1
        let gen = scanGeneration

        if !(hasIndex || indexedRootPath == root.path) {
            await ensureIndexAndSearch(forceRebuild: false)
            return
        }

        let start = Date()
        let q = ResultStore.normalizeKeyword(query)
        let matched = IndexSearch.filter(
            index: memoryIndex,
            query: q,
            limit: resultLimit,
            exclusions: filter
        )
        let ms = Int(Date().timeIntervalSince(start) * 1000)
        guard gen == scanGeneration else { return }
        result = ScanResult(
            mode: "name",
            root: root.path,
            count: matched.count,
            elapsed: "\(max(ms, 0))ms",
            files: matched,
            groups: nil,
            error: nil,
            fromCache: false
        )
        statusNote = "索引 \(memoryIndex.count)"
    }

    func openCached(_ item: CachedScan) {
        searchTask?.cancel()
        suppressLive = true
        root = URL(fileURLWithPath: item.root)
        mode = .name
        query = item.query
        suppressLive = false
        var r = item.result
        r.fromCache = true
        result = r
        statusNote = "历史"
        errorMessage = nil
        Task { await ensureIndexAndSearch(forceRebuild: false) }
    }

    func deleteCached(_ item: CachedScan) {
        do {
            try store.delete(id: item.id)
            refreshHistory()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func clearCache() {
        do {
            try store.clearAll()
            history = []
            memoryIndex = []
            indexedRootPath = nil
            indexCount = 0
            result = nil
            errorMessage = nil
            statusNote = "数据库已清空"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func refreshHistory() {
        do {
            history = try store.recent(limit: 40)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func reveal(_ path: String) {
        PlatformSupport.revealInFinder(path: path)
    }

    func openItem(_ path: String) {
        PlatformSupport.openItem(at: path)
    }

    func openContainingFolder(_ path: String) {
        PlatformSupport.revealInFinder(path: path)
    }

    func revealDatabase() {
        PlatformSupport.revealDatabase(at: store.databaseURL)
    }

    private func sortFiles(_ files: [FileEntry]) -> [FileEntry] {
        let asc = sortAscending
        return files.sorted { a, b in
            let cmp: ComparisonResult
            switch sort {
            case .name:
                cmp = a.name.localizedStandardCompare(b.name)
            case .path:
                cmp = a.parentPath.localizedStandardCompare(b.parentPath)
            case .size:
                if a.size == b.size {
                    cmp = a.name.localizedStandardCompare(b.name)
                } else {
                    cmp = a.size < b.size ? .orderedAscending : .orderedDescending
                }
            case .date:
                if a.modTime == b.modTime {
                    cmp = a.name.localizedStandardCompare(b.name)
                } else {
                    cmp = a.modTime < b.modTime ? .orderedAscending : .orderedDescending
                }
            }
            return asc ? cmp == .orderedAscending : cmp == .orderedDescending
        }
    }

    func toggleExcludedKind(_ kind: FileKind) {
        var next = filter
        if next.excludedKinds.contains(kind) {
            next.excludedKinds.remove(kind)
        } else {
            next.excludedKinds.insert(kind)
        }
        filter = next
    }

    @discardableResult
    func addExcludedExtension(_ raw: String) -> Bool {
        guard let ext = SearchFilter.normalizeExtension(raw) else { return false }
        var next = filter
        next.excludedExtensions.insert(ext)
        filter = next
        return true
    }

    func removeExcludedExtension(_ ext: String) {
        var next = filter
        next.excludedExtensions.remove(ext)
        filter = next
    }

    func clearFilter() {
        filter = .default
    }
}
