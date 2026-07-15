import Foundation

#if os(macOS)

/// Phase 1: shell out to the Go binary and decode JSON.
struct GoScanner: Scanning {
    /// Prefer bundled resource, then repo `bin/gogo-scan`, then PATH.
    var binaryPath: String

    init(binaryPath: String? = nil) {
        if let binaryPath {
            self.binaryPath = binaryPath
            return
        }
        if let bundled = Bundle.main.path(forResource: "gogo-scan", ofType: nil) {
            self.binaryPath = bundled
            return
        }
        let repoBin = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // macOS/
            .deletingLastPathComponent() // Gogo/
            .deletingLastPathComponent() // Gogo/ (project)
            .deletingLastPathComponent() // macos/
            .deletingLastPathComponent() // repo root
            .appendingPathComponent("bin/gogo-scan")
            .path
        if FileManager.default.isExecutableFile(atPath: repoBin) {
            self.binaryPath = repoBin
            return
        }
        self.binaryPath = "gogo-scan"
    }

    func scan(mode: ScanMode, root: URL, query: String, maxDepth: Int, limit: Int) async throws -> ScanResult {
        try await Task.detached(priority: .userInitiated) {
            try self.runProcess(
                arguments: [
                    "-mode", mode.rawValue,
                    "-root", root.path,
                    "-query", query,
                    "-max-depth", String(maxDepth),
                    "-limit", String(limit),
                    "-no-db",
                ]
            )
        }.value
    }

    /// Build Everything-style index as compact TSV (fast path for first open).
    func buildIndex(root: URL, maxDepth: Int, outPath: String) async throws -> ScanResult {
        try await Task.detached(priority: .userInitiated) {
            try self.runProcess(
                arguments: [
                    "-mode", "index",
                    "-root", root.path,
                    "-max-depth", String(maxDepth),
                    "-out", outPath,
                    "-no-db",
                ]
            )
        }.value
    }


    private func runProcess(arguments: [String]) throws -> ScanResult {
        let path = binaryPath
        if path != "gogo-scan", !FileManager.default.isExecutableFile(atPath: path) {
            throw ScannerError.binaryMissing(path)
        }

        let process = Process()
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr

        if path.hasPrefix("/") {
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = arguments
        } else {
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = [path] + arguments
        }

        do {
            try process.run()
        } catch {
            throw ScannerError.launchFailed(error.localizedDescription)
        }
        process.waitUntilExit()

        let data = stdout.fileHandleForReading.readDataToEndOfFile()
        let errData = stderr.fileHandleForReading.readDataToEndOfFile()
        let errText = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        guard let result = try? JSONDecoder().decode(ScanResult.self, from: data) else {
            if !errText.isEmpty { throw ScannerError.launchFailed(errText) }
            throw ScannerError.decodeFailed
        }
        if let e = result.error, !e.isEmpty {
            throw ScannerError.remote(e)
        }
        return result
    }
}

#endif
