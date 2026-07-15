import SwiftUI

@main
struct GogoApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        #if os(macOS)
        .windowStyle(.automatic)
        .windowToolbarStyle(.unified(showsTitle: true))
        .defaultSize(width: 1100, height: 700)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .newItem) {
                Button("选择搜索目录…") {
                    NotificationCenter.default.post(name: .gogoPickFolder, object: nil)
                }
                .keyboardShortcut("o", modifiers: [.command, .shift])

                Button("重新搜索") {
                    NotificationCenter.default.post(name: .gogoRunScan, object: nil)
                }
                .keyboardShortcut("r", modifiers: .command)

                Button("强制刷新") {
                    NotificationCenter.default.post(name: .gogoForceRefresh, object: nil)
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])

                Divider()

                Button("清空数据库…") {
                    NotificationCenter.default.post(name: .gogoClearDatabase, object: nil)
                }
                .keyboardShortcut("k", modifiers: [.command, .shift])
            }
        }
        #endif
    }
}

extension Notification.Name {
    static let gogoPickFolder = Notification.Name("gogoPickFolder")
    static let gogoRunScan = Notification.Name("gogoRunScan")
    static let gogoForceRefresh = Notification.Name("gogoForceRefresh")
    static let gogoClearDatabase = Notification.Name("gogoClearDatabase")
}
