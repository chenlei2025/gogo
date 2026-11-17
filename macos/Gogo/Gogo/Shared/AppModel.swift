import SwiftUI
#if os(macOS)
import AppKit
#endif

struct DisplayedRows {
    let files: [FileEntry]
    let offsets: [Int]

    var count: Int { offsets.count }
    subscript(row: Int) -> FileEntry { files[offsets[row]] }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var root: URL? {
        didSet {
            invalidateResultWork()
            invalidateIndexWork()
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
    /// Display order references the result array without retaining a sorted copy.
    @Published private(set) var displayedRows = DisplayedRows(files: [], offsets: [])
    @Published private(set) var isSorting = false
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
    private let store: ResultStore
    private var searchTask: Task<Void, Never>?
    private var searchWorker: Task<[FileEntry], Error>?
    private var sortWorker: Task<DisplayedRows, Error>?
    private var indexWorker: Task<(files: [FileEntry], elapsed: String, persist: Bool), Error>?
    private var persistWorker: Task<Void, Error>?
    private var loadingRootPath: String?
    private var indexGeneration = 0
    private var scanGeneration = 0
    private var sortGeneration = 0

    private var memoryIndex: [FileEntry] = []
    private var indexedRootPath: String?

    private let maxDepth = 20
    /// Cap for keyword search results. Empty query shows the full filtered index.
    private let resultLimit = 2000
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

    var databasePath: String {
        store.databaseURL.path
    }

    var hasIndex: Bool {
        indexedRootPath == root?.path && !memoryIndex.isEmpty
    }

    init(store: ResultStore = .shared, initialRoot: URL? = PlatformSupport.defaultRoot) {
        self.store = store
        refreshHistory()
        suppressLive = true
        root = initialRoot
        suppressLive = false
        // Prefer existing SQLite index; rebuild only when missing.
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
            // Size defaults to largest first.
            sortAscending = column != .size
        }
        refreshDisplayedFiles()
    }

    func scheduleLiveSearch(force: Bool = false) {
        searchTask?.cancel()
        invalidateResultWork()
        let delay: UInt64 = force ? 20_000_000 : 50_000_000
        searchTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delay)
            guard !Task.isCancelled else { return }
            await self?.runSearch()
        }
    }

    func runScanNow(forceRefresh: Bool = false) {
        searchTask?.cancel()
        invalidateResultWork()
        Task {
            if forceRefresh {
                await ensureIndexAndSearch(forceRebuild: true)
            } else {
                await runSearch()
            }
        }
    }

    /// Manual force rebuild of the file index for the current root.
    func forceRebuildIndex() {
        searchTask?.cancel()
        invalidateResultWork()
        Task { await ensureIndexAndSearch(forceRebuild: true) }
    }

    func ensureIndexAndSearch(forceRebuild: Bool) async {
        guard let root else {
            errorMessage = "请先选择搜索目录"
            return
        }
        let path = root.path
        if loadingRootPath == path, !forceRebuild { return }

        if !forceRebuild, indexedRootPath == path {
            await runSearch()
            return
        }

        invalidateIndexWork()
        let generation = indexGeneration
        loadingRootPath = path
        isIndexing = true
        isScanning = true
        errorMessage = nil
        statusNote = "正在建立索引…"
        defer {
            if generation == indexGeneration {
                indexWorker = nil
                loadingRootPath = nil
                isIndexing = false
                isScanning = false
            }
        }

        let store = store
        let depth = maxDepth
        #if os(macOS)
        let useSwift = useSwiftEngine
        let go = goScanner
        #endif
        let worker = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            if !forceRebuild, try store.indexCount(root: path) > 0 {
                var loaded = try store.loadIndex(root: path)
                if !loaded.isEmpty {
                    try IndexSearch.sortIndex(&loaded)
                    return (files: loaded, elapsed: "", persist: false)
                }
            }
            #if os(macOS)
            if !useSwift {
                let tmp = FileManager.default.temporaryDirectory
                    .appendingPathComponent("gogo-index-\(UUID().uuidString).tsv")
                defer {
                    if FileManager.default.fileExists(atPath: tmp.path) {
                        do { try FileManager.default.removeItem(at: tmp) }
                        catch { NSLog("Index temporary file cleanup failed: %@", error.localizedDescription) }
                    }
                }
                try Task.checkCancellation()
                let built = try await go.buildIndex(
                    root: root,
                    maxDepth: depth,
                    outPath: tmp.path
                )
                try Task.checkCancellation()
                var loaded = try IndexTSV.load(from: tmp)
                try IndexSearch.sortIndex(&loaded)
                return (files: loaded, elapsed: built.elapsed, persist: true)
            }
            #endif

            let built = try await SwiftScanner.buildIndex(root: root, maxDepth: depth)
            return (files: built.files, elapsed: built.elapsed, persist: true)
        }
        indexWorker = worker
        do {
            let built = try await withTaskCancellationHandler {
                try await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard generation == indexGeneration, !Task.isCancelled else { return }
            memoryIndex = built.files
            indexedRootPath = path
            indexCount = built.files.count
            statusNote = built.elapsed.isEmpty ? "索引 \(indexCount)" : "索引 \(indexCount) · \(built.elapsed)"
            if built.persist {
                persistIndex(built.files, path: path, elapsed: built.elapsed, generation: generation)
            }
            await runSearch()
        } catch is CancellationError {
            // A newer index request owns the state.
        } catch {
            if generation == indexGeneration { errorMessage = error.localizedDescription }
        }
    }

    private func persistIndex(_ files: [FileEntry], path: String, elapsed: String, generation: Int) {
        let store = store
        let worker = Task.detached(priority: .utility) {
            try store.replaceIndex(root: path, files: files, elapsed: elapsed)
        }
        persistWorker = worker
        Task { [weak self] in
            do {
                try await worker.value
            } catch is CancellationError {
                // Cancelled persistence rolls back its transaction.
            } catch {
                if let self, generation == self.indexGeneration {
                    self.errorMessage = error.localizedDescription
                }
            }
            if let self, generation == self.indexGeneration { self.persistWorker = nil }
        }
    }

    func runSearch() async {
        guard let root else { return }
        invalidateResultWork()
        let gen = scanGeneration

        if !(hasIndex || indexedRootPath == root.path) {
            await ensureIndexAndSearch(forceRebuild: false)
            return
        }

        let start = Date()
        let q = ResultStore.normalizeKeyword(query)
        // Empty query → full index (stable order). Keyword search keeps a result cap.
        let limit = q.isEmpty ? 0 : resultLimit
        let index = memoryIndex
        let exclusions = filter
        let worker = Task.detached(priority: .userInitiated) {
            try IndexSearch.filter(index: index, query: q, limit: limit, exclusions: exclusions)
        }
        searchWorker = worker
        defer {
            if gen == scanGeneration { searchWorker = nil }
        }
        do {
            let matched = try await withTaskCancellationHandler {
                try await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard gen == scanGeneration, !Task.isCancelled else { return }
            let ms = Int(Date().timeIntervalSince(start) * 1000)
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
            if matched.count < memoryIndex.count {
                statusNote = "显示 \(matched.count) / 索引 \(memoryIndex.count)"
            } else {
                statusNote = "索引 \(memoryIndex.count)"
            }
            refreshDisplayedFiles()
        } catch is CancellationError {
            // A newer query owns the result now.
        } catch {
            if gen == scanGeneration { errorMessage = error.localizedDescription }
        }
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
        searchTask?.cancel()
        invalidateResultWork()
        invalidateIndexWork()
        do {
            try store.clearAll()
            history = []
            memoryIndex = []
            indexedRootPath = nil
            indexCount = 0
            result = nil
            displayedRows = DisplayedRows(files: [], offsets: [])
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

    private func invalidateResultWork() {
        scanGeneration += 1
        sortGeneration += 1
        searchWorker?.cancel()
        searchWorker = nil
        sortWorker?.cancel()
        sortWorker = nil
        isSorting = false
    }

    private func invalidateIndexWork() {
        indexGeneration += 1
        indexWorker?.cancel()
        indexWorker = nil
        persistWorker?.cancel()
        persistWorker = nil
        loadingRootPath = nil
        isIndexing = false
        isScanning = false
    }

    private func refreshDisplayedFiles() {
        sortGeneration += 1
        sortWorker?.cancel()
        sortWorker = nil
        guard let files = result?.flatFiles else {
            displayedRows = DisplayedRows(files: [], offsets: [])
            isSorting = false
            return
        }

        if files.count < 2 {
            displayedRows = DisplayedRows(files: files, offsets: Array(files.indices))
            isSorting = false
            return
        }

        let gen = sortGeneration
        let column = sort
        let ascending = sortAscending
        isSorting = true

        let worker = Task.detached(priority: .userInitiated) {
            let offsets = try IndexSearch.sortOffsets(files, by: column, ascending: ascending)
            return DisplayedRows(files: files, offsets: offsets)
        }
        sortWorker = worker
        Task { [weak self] in
            do {
                let sorted = try await worker.value
                guard let self, gen == self.sortGeneration else { return }
                self.displayedRows = sorted
                self.isSorting = false
                self.sortWorker = nil
            } catch is CancellationError {
                // Superseded sorts must not publish stale rows.
            } catch {
                guard let self, gen == self.sortGeneration else { return }
                self.errorMessage = error.localizedDescription
                self.isSorting = false
                self.sortWorker = nil
            }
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
