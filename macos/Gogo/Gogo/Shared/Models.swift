import Foundation

/// Shared JSON contract with Go scanner (`internal/types`).
struct FileEntry: Codable, Identifiable, Hashable {
    var id: String { path }
    let path: String
    let name: String
    let ext: String
    let size: Int64
    let modTime: Int64
    let isDir: Bool
    let category: String?
    let hash: String?
    let score: Double?
    let match: String?

    var matchLabel: String {
        switch match {
        case "folder": return "文件夹"
        case "ext": return "后缀"
        case "name": return "文件名"
        default: return isDir ? "文件夹" : "文件"
        }
    }

    /// Parent directory — Everything-style Path column.
    var parentPath: String {
        (path as NSString).deletingLastPathComponent
    }

    var modifiedDate: Date {
        Date(timeIntervalSince1970: TimeInterval(modTime))
    }
}

struct FileGroup: Codable, Identifiable, Hashable {
    var id: String { key }
    let key: String
    let label: String
    let count: Int
    let files: [FileEntry]
}

struct ScanResult: Codable, Hashable {
    let mode: String
    let root: String
    let count: Int
    let elapsed: String
    let files: [FileEntry]?
    let groups: [FileGroup]?
    let error: String?
    var fromCache: Bool = false

    enum CodingKeys: String, CodingKey {
        case mode, root, count, elapsed, files, groups, error
    }

    /// Flatten groups into a single list (Everything shows a flat table).
    var flatFiles: [FileEntry] {
        if let files, !files.isEmpty { return files }
        if let groups {
            return groups.flatMap(\.files)
        }
        return []
    }
}

enum ScanMode: String, CaseIterable, Identifiable {
    case name

    var id: String { rawValue }

    var title: String { "全部" }

    var placeholder: String { "搜索文件名、文件夹或后缀…" }
}

enum ResultSort: String, CaseIterable, Identifiable {
    case name
    case path
    case size
    case date

    var id: String { rawValue }

    var title: String {
        switch self {
        case .name: return "名称"
        case .path: return "路径"
        case .size: return "大小"
        case .date: return "修改日期"
        }
    }
}

/// Coarse file kinds used by exclusion filters.
enum FileKind: String, CaseIterable, Identifiable, Codable, Hashable {
    case image, video, audio, document, text, code, archive, other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .image: return "图片"
        case .video: return "视频"
        case .audio: return "音频"
        case .document: return "文档"
        case .text: return "文本"
        case .code: return "代码"
        case .archive: return "压缩包"
        case .other: return "其他文件"
        }
    }

    static func kind(forExt ext: String) -> FileKind {
        switch ext.lowercased() {
        case ".jpg", ".jpeg", ".png", ".gif", ".webp", ".heic", ".heif", ".tiff", ".tif", ".bmp", ".svg", ".ico", ".raw", ".cr2", ".nef":
            return .image
        case ".mp4", ".mov", ".m4v", ".avi", ".mkv", ".webm", ".wmv", ".flv":
            return .video
        case ".mp3", ".aac", ".wav", ".flac", ".m4a", ".ogg", ".aiff", ".wma":
            return .audio
        case ".pdf", ".doc", ".docx", ".xls", ".xlsx", ".ppt", ".pptx", ".pages", ".numbers", ".key", ".rtf", ".odt":
            return .document
        case ".txt", ".md", ".csv", ".json", ".xml", ".yaml", ".yml", ".log", ".ini", ".toml":
            return .text
        case ".swift", ".go", ".py", ".js", ".ts", ".tsx", ".jsx", ".rs", ".c", ".cpp", ".h", ".hpp", ".m", ".mm", ".java", ".kt", ".cs", ".rb", ".php", ".sh", ".zsh", ".bash", ".sql", ".html", ".css", ".scss", ".vue", ".dart":
            return .code
        case ".zip", ".rar", ".7z", ".tar", ".gz", ".tgz", ".bz2", ".xz", ".dmg", ".pkg", ".iso":
            return .archive
        default:
            return .other
        }
    }
}

/// Result exclusions applied after index match (Everything-style filters).
struct SearchFilter: Equatable, Codable {
    var excludeFolders = false
    var excludeFiles = false
    var excludedKinds: Set<FileKind> = []
    /// Normalized extensions like ".png", ".swift".
    var excludedExtensions: Set<String> = []
    /// Only keep files larger than this threshold (0 = off).
    var largeFileThreshold: LargeFileThreshold = .off

    static let `default` = SearchFilter()

    var isActive: Bool {
        excludeFolders || excludeFiles || !excludedKinds.isEmpty
            || !excludedExtensions.isEmpty || largeFileThreshold != .off
    }

    var summary: String {
        var parts: [String] = []
        if largeFileThreshold != .off {
            parts.append("大文件\(largeFileThreshold.title)")
        }
        if excludeFolders { parts.append("排除文件夹") }
        if excludeFiles { parts.append("排除文件") }
        let kinds = excludedKinds.sorted { $0.title < $1.title }.map(\.title)
        if !kinds.isEmpty {
            parts.append("排除" + kinds.joined(separator: "、"))
        }
        if !excludedExtensions.isEmpty {
            parts.append("排除" + excludedExtensions.sorted().joined(separator: "、"))
        }
        return parts.joined(separator: " · ")
    }

    func allows(_ entry: FileEntry) -> Bool {
        if largeFileThreshold != .off {
            // Large-file mode: folders out; only files above threshold.
            if entry.isDir { return false }
            if entry.size <= largeFileThreshold.bytes { return false }
        }
        if entry.isDir {
            return !excludeFolders
        }
        if excludeFiles { return false }
        if !excludedKinds.isEmpty,
           excludedKinds.contains(FileKind.kind(forExt: entry.ext)) {
            return false
        }
        if !excludedExtensions.isEmpty {
            let ext = entry.ext.lowercased()
            if !ext.isEmpty, excludedExtensions.contains(ext) {
                return false
            }
        }
        return true
    }

    /// Accepts `png`, `.png`, `*.png` → `.png`.
    static func normalizeExtension(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s.hasPrefix("*.") { s = String(s.dropFirst()) }
        if s.hasPrefix(".") { s = String(s.dropFirst()) }
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard !s.isEmpty else { return nil }
        guard s.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "+" || $0 == "-" || $0 == "_" }) else {
            return nil
        }
        return ".\(s)"
    }

    private static let defaultsKey = "gogo.searchFilter"

    static func load() -> SearchFilter {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode(SearchFilter.self, from: data) else {
            return .default
        }
        return decoded
    }

    func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        UserDefaults.standard.set(data, forKey: Self.defaultsKey)
    }
}

/// Configurable minimum size for “大文件搜索”.
enum LargeFileThreshold: Int, CaseIterable, Identifiable, Codable, Hashable {
    case off = 0
    case over50M = 50
    case over100M = 100
    case over200M = 200
    case over300M = 300
    case over400M = 400

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .off: return "关闭"
        case .over50M: return ">50M"
        case .over100M: return ">100M"
        case .over200M: return ">200M"
        case .over300M: return ">300M"
        case .over400M: return ">400M"
        }
    }

    var menuTitle: String {
        switch self {
        case .off: return "关闭"
        default: return title
        }
    }

    /// Bytes threshold; files must be strictly larger (`>`).
    var bytes: Int64 {
        Int64(rawValue) * 1024 * 1024
    }
}
