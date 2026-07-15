import Foundation

/// Shared scanner contract — Go on macOS, Swift everywhere.
protocol Scanning: Sendable {
    func scan(mode: ScanMode, root: URL, query: String, maxDepth: Int, limit: Int) async throws -> ScanResult
}

enum ScannerError: LocalizedError {
    case binaryMissing(String)
    case launchFailed(String)
    case decodeFailed
    case remote(String)
    case unsupported

    var errorDescription: String? {
        switch self {
        case .binaryMissing(let p): return "找不到扫描引擎：\(p)"
        case .launchFailed(let m): return "启动扫描失败：\(m)"
        case .decodeFailed: return "无法解析扫描结果"
        case .remote(let m): return m
        case .unsupported: return "当前平台不支持该引擎"
        }
    }
}
