# 开发指南

## 环境要求

- macOS 14+
- Xcode 16+（含 iOS 17 SDK）
- Go 1.22+（仅 macOS Go 扫描器）

## 一键命令

```bash
./run          # 编译 Go + 生成工程 + 编译并打开 macOS App
./run ios      # 生成工程 + 编译 Gogo-iOS（Simulator）
```

## 工程生成

源码按目录组织后，由脚本生成双 target 工程（勿手改 pbxproj 为主流程）：

```bash
python3 scripts/gen-xcodeproj.py
open macos/Gogo/Gogo.xcodeproj
```

| Scheme | 产物 | 用途 |
|--------|------|------|
| `Gogo` | `Gogo.app` | macOS |
| `Gogo-iOS` | `Gogo-iOS.app` | iPhone / iPad |

`project.yml` 为 XcodeGen 风格备忘；当前以 `gen-xcodeproj.py` 为准。

## 手动编译

### Go

```bash
./scripts/build-scanner.sh
# → bin/gogo-scan
```

### macOS App

```bash
cd macos/Gogo
xcodebuild -scheme Gogo -configuration Debug \
  -derivedDataPath ../../.derivedData \
  -destination 'platform=macOS' build
```

### iOS（模拟器）

```bash
cd macos/Gogo
xcodebuild -scheme Gogo-iOS -configuration Debug \
  -derivedDataPath ../../.derivedData \
  -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO build
```

## 搜索回归与性能检查

```bash
bash scripts/check-search.sh
bash scripts/check-search.sh --benchmark
```

第一条使用临时 SQLite 数据库验证排名、Unicode、结果上限、排除条件、大文件阈值、四列排序、取消任务和快速切换查询/排序后的结果一致性，不访问用户的索引数据库。使用 `xcrun swiftc`，确保编译器与 Xcode SDK 匹配。

第二条以 Release 优化编译，在固定乱序的 10 万条合成记录上测搜索耗时、CPU 时间和进程峰值内存；广泛匹配的本机检查预算为 400ms。该预算不是跨设备 SLA，基准不包含索引建立、表格渲染或 GPU 开销；低端 iPhone/iPad 仍需真机 Instruments 测量。

## 调试建议

1. **索引慢 / 结果缺文件**：看 walk 排除列表（`scanner/internal/walk`、SwiftScanner 的 exclude）；`.app` 只作为单项、不递归内部。
2. **SQLite disk I/O**：勿让 Go 与 App 同时写同一 `cache.db`；正式路径是 TSV → 内存 → App 独占写库。
3. **`open` 报 -1712**：`./run` 会先 `pkill Gogo` 再用 `open -n`；也可直接跑 `.app/Contents/MacOS/Gogo`。
4. **对比引擎**：macOS 菜单打开「Swift 引擎」，与 Go 索引结果对照。

## 清空本地数据

```bash
./bin/gogo-scan -clear-db
# 或删除
rm -f ~/Library/Application\ Support/Gogo/cache.db*
```

## 代码约定

- 共享逻辑放 `Shared/`，平台 API 放 `macOS/`、`iOS/` 或 `Platform.swift` 的 `#if os`
- 新增 Swift 文件后重新执行 `gen-xcodeproj.py`
- 改 JSON 字段时同步 Go `types` 与 Swift `Models`
