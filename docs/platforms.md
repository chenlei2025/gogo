# 多平台说明

## 目标对照

| | macOS (`Gogo`) | iOS (`Gogo-iOS`) |
|--|----------------|------------------|
| Bundle ID | `com.chenlei.gogo` | `com.chenlei.gogo.ios` |
| 最低系统 | macOS 14 | iOS 17（iPhone + iPad） |
| 索引引擎 | Go（默认）/ Swift | 仅 Swift |
| 根目录 | 默认可扫 Home | 必须用户授权目录 |
| 分发形态 | `.app` / DMG / Mac App Store | `.ipa` / TestFlight / App Store |

## 开发运行

```bash
./run                 # macOS
./run ios             # 编译 iOS Simulator
open macos/Gogo/Gogo.xcodeproj
```

Xcode 中切换 scheme：

- **Gogo** → My Mac
- **Gogo-iOS** → iPhone / iPad 模拟器或真机

## macOS 安装包（概要）

```bash
cd macos/Gogo
xcodebuild -scheme Gogo -configuration Release \
  -derivedDataPath ../../.derivedData \
  -destination 'platform=macOS' build
# 产物：.derivedData/Build/Products/Release/Gogo.app
```

对外分发建议：Developer ID 签名 → Notary 公证 → stapler → 打成 DMG。

上架 Mac App Store 需开启沙盒，并用 security-scoped bookmarks 访问用户目录（不能默认扫整个 Home）。

## iOS / iPadOS 安装包（概要）

1. 在 Xcode 配置 Team / Signing
2. Product → Archive
3. Distribute：Ad Hoc / App Store Connect / Enterprise

或：

```bash
xcodebuild -scheme Gogo-iOS -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath build/Gogo.xcarchive archive

xcodebuild -exportArchive \
  -archivePath build/Gogo.xcarchive \
  -exportPath build/ipa \
  -exportOptionsPlist ExportOptions.plist
```

## 能力边界（iOS）

系统不允许第三方 App 枚举整机文件树。Gogo-iOS 的定位是：

- 在用户通过「文件」选中的目录内
- 建立索引并做 Everything 风格的文件名过滤

后续可增强：书签持久化、Files 集成、后台刷新等。

## 共享与隔离

- **共享**：UI、模型、内存搜索、SQLite、Swift 遍历、过滤
- **仅 macOS**：`GoScanner`、菜单栏命令、NSOpenPanel、访达集成
- **仅 iOS**：`FolderPicker`、无默认 Home 索引
