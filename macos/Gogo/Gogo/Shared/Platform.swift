import Foundation
import SwiftUI

#if canImport(AppKit)
import AppKit
#endif
#if canImport(UIKit)
import UIKit
#endif

enum PlatformSupport {
    /// macOS can shell out to Go; iOS uses Swift-only indexing.
    static var supportsGoScanner: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }

    /// Full home-directory indexing is a macOS capability.
    static var supportsHomeIndexing: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }

    static var defaultRoot: URL? {
        #if os(macOS)
        FileManager.default.homeDirectoryForCurrentUser
        #else
        nil
        #endif
    }

    static func openItem(at path: String) {
        let url = URL(fileURLWithPath: path)
        #if os(macOS)
        NSWorkspace.shared.open(url)
        #else
        // iOS: reveal is limited; Files app handoff is a later step.
        #endif
    }

    static func revealInFinder(path: String) {
        #if os(macOS)
        let url = URL(fileURLWithPath: path)
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: path, isDirectory: &isDir)
        if isDir.boolValue {
            NSWorkspace.shared.open(url)
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
        #endif
    }

    static func revealDatabase(at url: URL) {
        #if os(macOS)
        NSWorkspace.shared.activateFileViewerSelecting([url])
        #endif
    }
}

extension Color {
    static var gogoWindowBackground: Color {
        #if os(macOS)
        Color(nsColor: .windowBackgroundColor)
        #else
        Color(uiColor: .systemBackground)
        #endif
    }

    static var gogoControlBackground: Color {
        #if os(macOS)
        Color(nsColor: .controlBackgroundColor)
        #else
        Color(uiColor: .secondarySystemBackground)
        #endif
    }

    static var gogoTextBackground: Color {
        #if os(macOS)
        Color(nsColor: .textBackgroundColor)
        #else
        Color(uiColor: .tertiarySystemBackground)
        #endif
    }

    static var gogoSeparator: Color {
        #if os(macOS)
        Color(nsColor: .separatorColor)
        #else
        Color(uiColor: .separator)
        #endif
    }
}
