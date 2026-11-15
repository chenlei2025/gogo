import Foundation
import SQLite3

/// Lightweight SQLite cache for scan results (Application Support/Gogo/cache.db).
final class ResultStore: @unchecked Sendable {
    static let shared: ResultStore = {
        do {
            return try ResultStore()
        } catch {
            fatalError("ResultStore init failed: \(error)")
        }
    }()

    /// Max retained scans (oldest purged).
    var maxEntries: Int = 50
    /// Cache TTL in seconds (default 7 days). 0 = never expire by age.
    var ttlSeconds: TimeInterval = 7 * 24 * 3600

    private let db: OpaquePointer
    private let lock = NSLock()
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    let databaseURL: URL

    init(databaseURL: URL? = nil) throws {
        let url = try databaseURL ?? Self.defaultDatabaseURL()
        self.databaseURL = url
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(url.path, &handle, flags, nil) == SQLITE_OK, let handle else {
            throw StoreError.openFailed(url.path)
        }
        self.db = handle
        try exec("PRAGMA journal_mode=WAL;")
        try exec("PRAGMA synchronous=NORMAL;")
        try exec("PRAGMA busy_timeout=10000;")
        try exec("PRAGMA foreign_keys=ON;")
        try migrate()
    }

    deinit {
        sqlite3_close(db)
    }

    static func defaultDatabaseURL() throws -> URL {
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        return base.appendingPathComponent("Gogo/cache.db", isDirectory: false)
    }

    // MARK: - Public API

    @discardableResult
    func save(result: ScanResult, query: String, engine: String) throws -> Int64 {
        lock.lock()
        defer { lock.unlock() }

        let payload = try encoder.encode(result)
        guard let payloadStr = String(data: payload, encoding: .utf8) else {
            throw StoreError.encodeFailed
        }
        let now = Int64(Date().timeIntervalSince1970)
        let normalizedQuery = Self.normalizeKeyword(query)

        // Same keyword keeps only the latest history row.
        try deleteByKeywordLocked(normalizedQuery)

        let sql = """
        INSERT INTO scans(mode, root, query, engine, count, elapsed, payload, created_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?);
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw StoreError.prepareFailed(lastError())
        }
        defer { sqlite3_finalize(stmt) }

        bindText(stmt, 1, result.mode)
        bindText(stmt, 2, result.root)
        bindText(stmt, 3, normalizedQuery)
        bindText(stmt, 4, engine)
        sqlite3_bind_int64(stmt, 5, Int64(result.count))
        bindText(stmt, 6, result.elapsed)
        bindText(stmt, 7, payloadStr)
        sqlite3_bind_int64(stmt, 8, now)

        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw StoreError.stepFailed(lastError())
        }
        let id = sqlite3_last_insert_rowid(db)
        try purgeLocked()
        return id
    }

    /// Trim + lowercase so "PDF" / "pdf" count as one keyword.
    static func normalizeKeyword(_ query: String) -> String {
        query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private func deleteByKeywordLocked(_ keyword: String) throws {
        let sql = "DELETE FROM scans WHERE LOWER(TRIM(query)) = ?;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw StoreError.prepareFailed(lastError())
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, keyword)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw StoreError.stepFailed(lastError())
        }
    }

    /// Exact lookup for mode+root+query within TTL.
    func cached(mode: ScanMode, root: String, query: String) throws -> CachedScan? {
        lock.lock()
        defer { lock.unlock() }

        let minCreated: Int64
        if ttlSeconds > 0 {
            minCreated = Int64(Date().timeIntervalSince1970 - ttlSeconds)
        } else {
            minCreated = 0
        }

        let sql = """
        SELECT id, mode, root, query, engine, count, elapsed, payload, created_at
        FROM scans
        WHERE mode = ? AND root = ? AND query = ? AND created_at >= ?
        ORDER BY created_at DESC
        LIMIT 1;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw StoreError.prepareFailed(lastError())
        }
        defer { sqlite3_finalize(stmt) }

        bindText(stmt, 1, mode.rawValue)
        bindText(stmt, 2, root)
        bindText(stmt, 3, Self.normalizeKeyword(query))
        sqlite3_bind_int64(stmt, 4, minCreated)

        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return try rowToCached(stmt)
    }

    func recent(limit: Int = 30) throws -> [CachedScan] {
        lock.lock()
        defer { lock.unlock() }

        // One row per keyword (case-insensitive), newest first.
        let sql = """
        SELECT id, mode, root, query, engine, count, elapsed, payload, created_at
        FROM scans
        WHERE id IN (
            SELECT MAX(id) FROM scans GROUP BY LOWER(TRIM(query))
        )
        ORDER BY created_at DESC
        LIMIT ?;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw StoreError.prepareFailed(lastError())
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int(stmt, 1, Int32(limit))

        var rows: [CachedScan] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            rows.append(try rowToCached(stmt))
        }
        return rows
    }

    func load(id: Int64) throws -> CachedScan? {
        lock.lock()
        defer { lock.unlock() }

        let sql = """
        SELECT id, mode, root, query, engine, count, elapsed, payload, created_at
        FROM scans WHERE id = ? LIMIT 1;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw StoreError.prepareFailed(lastError())
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, id)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return try rowToCached(stmt)
    }

    func delete(id: Int64) throws {
        lock.lock()
        defer { lock.unlock() }
        try exec("DELETE FROM scans WHERE id = \(id);")
    }

    // MARK: - Internals

    private func migrate() throws {
        try exec("""
        CREATE TABLE IF NOT EXISTS scans (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            mode TEXT NOT NULL,
            root TEXT NOT NULL,
            query TEXT NOT NULL DEFAULT '',
            engine TEXT NOT NULL DEFAULT 'go',
            count INTEGER NOT NULL DEFAULT 0,
            elapsed TEXT,
            payload TEXT NOT NULL,
            created_at INTEGER NOT NULL
        );
        """)
        try exec("CREATE INDEX IF NOT EXISTS idx_scans_lookup ON scans(mode, root, query, created_at);")
        try exec("CREATE INDEX IF NOT EXISTS idx_scans_created ON scans(created_at DESC);")
        try exec("""
        DELETE FROM scans WHERE id NOT IN (
            SELECT MAX(id) FROM scans GROUP BY LOWER(TRIM(query))
        );
        """)
        try exec("""
        CREATE TABLE IF NOT EXISTS file_index (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            root TEXT NOT NULL,
            path TEXT NOT NULL,
            name TEXT NOT NULL,
            name_lower TEXT NOT NULL,
            ext TEXT NOT NULL DEFAULT '',
            size INTEGER NOT NULL DEFAULT 0,
            mod_time INTEGER NOT NULL DEFAULT 0,
            is_dir INTEGER NOT NULL DEFAULT 0
        );
        """)
        try exec("CREATE INDEX IF NOT EXISTS idx_file_root ON file_index(root);")
        try exec("CREATE INDEX IF NOT EXISTS idx_file_name ON file_index(root, name_lower);")
        try exec("CREATE INDEX IF NOT EXISTS idx_file_ext ON file_index(root, ext);")
        try exec("""
        CREATE TABLE IF NOT EXISTS index_meta (
            root TEXT PRIMARY KEY,
            count INTEGER NOT NULL DEFAULT 0,
            built_at INTEGER NOT NULL DEFAULT 0,
            elapsed TEXT
        );
        """)
    }

    // MARK: - File index (Everything-style)

    func loadIndex(root: String) throws -> [FileEntry] {
        lock.lock()
        defer { lock.unlock() }
        try Task.checkCancellation()

        let sql = """
        SELECT path, name, ext, size, mod_time, is_dir
        FROM file_index WHERE root = ?;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw StoreError.prepareFailed(lastError())
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, root)

        var out: [FileEntry] = []
        out.reserveCapacity(4096)
        var step = sqlite3_step(stmt)
        while step == SQLITE_ROW {
            if out.count % 256 == 0 { try Task.checkCancellation() }
            let path = columnText(stmt, 0)
            let name = columnText(stmt, 1)
            let ext = columnText(stmt, 2)
            let size = sqlite3_column_int64(stmt, 3)
            let mod = sqlite3_column_int64(stmt, 4)
            let isDir = sqlite3_column_int64(stmt, 5) == 1
            out.append(FileEntry(
                path: path, name: name, ext: ext, size: size, modTime: mod,
                isDir: isDir, category: nil, hash: nil, score: nil, match: nil
            ))
            step = sqlite3_step(stmt)
        }
        guard step == SQLITE_DONE else { throw StoreError.stepFailed(lastError()) }
        return out
    }

    func indexCount(root: String) throws -> Int {
        lock.lock()
        defer { lock.unlock() }
        let sql = "SELECT count FROM index_meta WHERE root = ? LIMIT 1;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw StoreError.prepareFailed(lastError())
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, root)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return 0 }
        return Int(sqlite3_column_int64(stmt, 0))
    }

    /// Import file_index built by Go into a temp DB (avoids dual-writer I/O errors on cache.db).
    func importIndex(fromTemporaryDB tempURL: URL, root: String) throws {
        lock.lock()
        defer { lock.unlock() }

        var src: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(tempURL.path, &src, flags, nil) == SQLITE_OK, let src else {
            throw StoreError.openFailed(tempURL.path)
        }
        defer { sqlite3_close(src) }

        try exec("BEGIN IMMEDIATE;")
        do {
            var del: OpaquePointer?
            guard sqlite3_prepare_v2(db, "DELETE FROM file_index WHERE root = ?;", -1, &del, nil) == SQLITE_OK, let del else {
                throw StoreError.prepareFailed(lastError())
            }
            defer { sqlite3_finalize(del) }
            bindText(del, 1, root)
            guard sqlite3_step(del) == SQLITE_DONE else {
                throw StoreError.stepFailed(lastError())
            }

            let selectSQL = """
            SELECT path, name, name_lower, ext, size, mod_time, is_dir
            FROM file_index WHERE root = ?;
            """
            var sel: OpaquePointer?
            guard sqlite3_prepare_v2(src, selectSQL, -1, &sel, nil) == SQLITE_OK, let sel else {
                throw StoreError.prepareFailed(String(cString: sqlite3_errmsg(src)))
            }
            defer { sqlite3_finalize(sel) }
            Self.bindTextStatic(sel, 1, root)

            let insertSQL = """
            INSERT INTO file_index(root, path, name, name_lower, ext, size, mod_time, is_dir)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?);
            """
            var ins: OpaquePointer?
            guard sqlite3_prepare_v2(db, insertSQL, -1, &ins, nil) == SQLITE_OK, let ins else {
                throw StoreError.prepareFailed(lastError())
            }
            defer { sqlite3_finalize(ins) }

            var count = 0
            while sqlite3_step(sel) == SQLITE_ROW {
                sqlite3_reset(ins)
                sqlite3_clear_bindings(ins)
                bindText(ins, 1, root)
                bindText(ins, 2, Self.columnTextStatic(sel, 0))
                bindText(ins, 3, Self.columnTextStatic(sel, 1))
                bindText(ins, 4, Self.columnTextStatic(sel, 2))
                bindText(ins, 5, Self.columnTextStatic(sel, 3))
                sqlite3_bind_int64(ins, 6, sqlite3_column_int64(sel, 4))
                sqlite3_bind_int64(ins, 7, sqlite3_column_int64(sel, 5))
                sqlite3_bind_int64(ins, 8, sqlite3_column_int64(sel, 6))
                guard sqlite3_step(ins) == SQLITE_DONE else {
                    throw StoreError.stepFailed(lastError())
                }
                count += 1
            }

            var meta: OpaquePointer?
            let metaSQL = """
            INSERT INTO index_meta(root, count, built_at, elapsed) VALUES (?, ?, ?, ?)
            ON CONFLICT(root) DO UPDATE SET
              count=excluded.count, built_at=excluded.built_at, elapsed=excluded.elapsed;
            """
            guard sqlite3_prepare_v2(db, metaSQL, -1, &meta, nil) == SQLITE_OK, let meta else {
                throw StoreError.prepareFailed(lastError())
            }
            defer { sqlite3_finalize(meta) }
            bindText(meta, 1, root)
            sqlite3_bind_int64(meta, 2, Int64(count))
            sqlite3_bind_int64(meta, 3, Int64(Date().timeIntervalSince1970))
            bindText(meta, 4, "")
            guard sqlite3_step(meta) == SQLITE_DONE else {
                throw StoreError.stepFailed(lastError())
            }

            try exec("COMMIT;")
        } catch {
            _ = try? exec("ROLLBACK;")
            throw error
        }
    }

    /// Replace file_index for root from an in-memory list (background persist).
    func replaceIndex(root: String, files: [FileEntry], elapsed: String) throws {
        lock.lock()
        defer { lock.unlock() }
        try Task.checkCancellation()

        try exec("PRAGMA synchronous=OFF;")
        try exec("BEGIN IMMEDIATE;")
        do {
            var del: OpaquePointer?
            guard sqlite3_prepare_v2(db, "DELETE FROM file_index WHERE root = ?;", -1, &del, nil) == SQLITE_OK, let del else {
                throw StoreError.prepareFailed(lastError())
            }
            defer { sqlite3_finalize(del) }
            bindText(del, 1, root)
            guard sqlite3_step(del) == SQLITE_DONE else {
                throw StoreError.stepFailed(lastError())
            }

            let insertSQL = """
            INSERT INTO file_index(root, path, name, name_lower, ext, size, mod_time, is_dir)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?);
            """
            var ins: OpaquePointer?
            guard sqlite3_prepare_v2(db, insertSQL, -1, &ins, nil) == SQLITE_OK, let ins else {
                throw StoreError.prepareFailed(lastError())
            }
            defer { sqlite3_finalize(ins) }

            for (offset, f) in files.enumerated() {
                if offset % 256 == 0 { try Task.checkCancellation() }
                sqlite3_reset(ins)
                sqlite3_clear_bindings(ins)
                bindText(ins, 1, root)
                bindText(ins, 2, f.path)
                bindText(ins, 3, f.name)
                bindText(ins, 4, f.name.lowercased())
                bindText(ins, 5, f.ext)
                sqlite3_bind_int64(ins, 6, f.size)
                sqlite3_bind_int64(ins, 7, f.modTime)
                sqlite3_bind_int64(ins, 8, f.isDir ? 1 : 0)
                guard sqlite3_step(ins) == SQLITE_DONE else {
                    throw StoreError.stepFailed(lastError())
                }
            }

            var meta: OpaquePointer?
            let metaSQL = """
            INSERT INTO index_meta(root, count, built_at, elapsed) VALUES (?, ?, ?, ?)
            ON CONFLICT(root) DO UPDATE SET
              count=excluded.count, built_at=excluded.built_at, elapsed=excluded.elapsed;
            """
            guard sqlite3_prepare_v2(db, metaSQL, -1, &meta, nil) == SQLITE_OK, let meta else {
                throw StoreError.prepareFailed(lastError())
            }
            defer { sqlite3_finalize(meta) }
            bindText(meta, 1, root)
            sqlite3_bind_int64(meta, 2, Int64(files.count))
            sqlite3_bind_int64(meta, 3, Int64(Date().timeIntervalSince1970))
            bindText(meta, 4, elapsed)
            guard sqlite3_step(meta) == SQLITE_DONE else {
                throw StoreError.stepFailed(lastError())
            }

            try Task.checkCancellation()
            try exec("COMMIT;")
            try exec("PRAGMA synchronous=NORMAL;")
            try exec("PRAGMA wal_checkpoint(PASSIVE);")
        } catch {
            _ = try? exec("ROLLBACK;")
            _ = try? exec("PRAGMA synchronous=NORMAL;")
            throw error
        }
    }

    func clearAll() throws {
        lock.lock()
        defer { lock.unlock() }
        try exec("DELETE FROM scans;")
        try exec("DELETE FROM file_index;")
        try exec("DELETE FROM index_meta;")
        // Avoid VACUUM here — it often fails with disk I/O when WAL sidecars exist.
        try exec("PRAGMA wal_checkpoint(TRUNCATE);")
    }

    private func purgeLocked() throws {
        if ttlSeconds > 0 {
            let cutoff = Int64(Date().timeIntervalSince1970 - ttlSeconds)
            try exec("DELETE FROM scans WHERE created_at < \(cutoff);")
        }
        try exec("""
        DELETE FROM scans WHERE id NOT IN (
            SELECT id FROM scans ORDER BY created_at DESC LIMIT \(maxEntries)
        );
        """)
    }

    private func rowToCached(_ stmt: OpaquePointer) throws -> CachedScan {
        let id = sqlite3_column_int64(stmt, 0)
        let mode = columnText(stmt, 1)
        let root = columnText(stmt, 2)
        let query = columnText(stmt, 3)
        let engine = columnText(stmt, 4)
        let count = Int(sqlite3_column_int64(stmt, 5))
        let elapsed = columnText(stmt, 6)
        let payload = columnText(stmt, 7)
        let createdAt = sqlite3_column_int64(stmt, 8)

        guard let data = payload.data(using: .utf8) else {
            throw StoreError.decodeFailed
        }
        let result = try decoder.decode(ScanResult.self, from: data)
        return CachedScan(
            id: id,
            mode: mode,
            root: root,
            query: query,
            engine: engine,
            count: count,
            elapsed: elapsed,
            createdAt: Date(timeIntervalSince1970: TimeInterval(createdAt)),
            result: result
        )
    }

    private func exec(_ sql: String) throws {
        var err: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(db, sql, nil, nil, &err) == SQLITE_OK else {
            let message = err.map { String(cString: $0) } ?? "unknown"
            sqlite3_free(err)
            throw StoreError.execFailed(message)
        }
    }

    private func lastError() -> String {
        String(cString: sqlite3_errmsg(db))
    }

    private func bindText(_ stmt: OpaquePointer, _ index: Int32, _ value: String) {
        Self.bindTextStatic(stmt, index, value)
    }

    private func columnText(_ stmt: OpaquePointer, _ index: Int32) -> String {
        Self.columnTextStatic(stmt, index)
    }

    private static func bindTextStatic(_ stmt: OpaquePointer, _ index: Int32, _ value: String) {
        sqlite3_bind_text(stmt, index, value, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
    }

    private static func columnTextStatic(_ stmt: OpaquePointer, _ index: Int32) -> String {
        guard let c = sqlite3_column_text(stmt, index) else { return "" }
        return String(cString: c)
    }
}

struct CachedScan: Identifiable, Hashable {
    let id: Int64
    let mode: String
    let root: String
    let query: String
    let engine: String
    let count: Int
    let elapsed: String
    let createdAt: Date
    let result: ScanResult

    var title: String {
        let q = query.isEmpty ? "（全部）" : query
        let modeTitle = ScanMode(rawValue: mode)?.title ?? mode
        return "\(modeTitle) · \(q)"
    }

    var subtitle: String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.unitsStyle = .short
        let when = formatter.localizedString(for: createdAt, relativeTo: Date())
        return "\(count) 项 · \(engine) · \(when)"
    }
}

enum StoreError: LocalizedError {
    case openFailed(String)
    case prepareFailed(String)
    case stepFailed(String)
    case execFailed(String)
    case encodeFailed
    case decodeFailed

    var errorDescription: String? {
        switch self {
        case .openFailed(let p): return "无法打开数据库：\(p)"
        case .prepareFailed(let m): return "SQL 准备失败：\(m)"
        case .stepFailed(let m): return "SQL 执行失败：\(m)"
        case .execFailed(let m): return "SQL 错误：\(m)"
        case .encodeFailed: return "结果编码失败"
        case .decodeFailed: return "缓存解码失败"
        }
    }
}
