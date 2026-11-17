# 架构说明

## 总览

```
                    ┌─────────────────────────────────────┐
                    │           SwiftUI App               │
                    │  ContentView ← AppModel ← IndexSearch│
                    │         │                ▲          │
                    │         │           memoryIndex     │
                    │         ▼                           │
                    │    ResultStore (SQLite)             │
                    └─────────┬───────────────────────────┘
                              │
           ┌──────────────────┼──────────────────┐
           │ macOS            │                  │ iOS
           ▼                  ▼                  ▼
     GoScanner          SwiftScanner       SwiftScanner
     (gogo-scan)        (FileManager)      + FolderPicker
           │
           ▼
     walk → TSV → 内存；SQLite 后台落盘
```

## 源码分层

```
macos/Gogo/Gogo/
├── Shared/          # 双端共享
│   ├── Models.swift         # FileEntry / SearchFilter / FileKind
│   ├── IndexSearch.swift    # 内存过滤
│   ├── IndexTSV.swift       # TSV 解析
│   ├── AppModel.swift       # 状态与索引流程
│   ├── ContentView.swift    # Everything 风格 UI
│   ├── ResultStore.swift    # SQLite
│   ├── SwiftScanner.swift   # 纯 Swift 遍历
│   ├── Scanning.swift       # 引擎协议
│   ├── Platform.swift       # 平台差异封装
│   ├── GogoApp.swift        # @main 入口
│   └── Theme.swift
├── macOS/
│   ├── GoScanner.swift      # 调 gogo-scan
│   └── Info.plist
└── iOS/
    ├── FolderPicker.swift   # UIDocumentPicker
    └── Info.plist
```

Go 侧：

```
scanner/
├── cmd/gogo-scan/     # CLI 入口
└── internal/
    ├── walk/          # 并发目录遍历
    ├── name/          # 名称匹配（CLI name 模式）
    ├── store/         # SQLite + TSV
    ├── types/         # JSON 契约（与 Models.swift 对齐）
    ├── classify/      # 历史同类逻辑（CLI 仍可调用）
    └── dup/           # 历史重复逻辑
```

## 索引数据流（macOS 默认）

1. App 启动或换根目录 → `ensureIndexAndSearch`
2. 若 SQLite 已有该 root 的 `file_index` → 载入内存 → 搜索
3. 否则调用 `gogo-scan -mode index -out xxx.tsv`
4. Swift 解析 TSV → `memoryIndex` → **立即可搜**
5. 后台 `ResultStore.replaceIndex` 写入 SQLite，供下次启动

内存索引排序直接原地完成，避免大型目录在排序时同时保留两份完整索引。

关键路径：`path \t name \t ext \t is_dir \t size \t mod_time`

## 搜索数据流

1. 输入防抖（约 50ms）→ `runSearch`
2. 后台任务执行 `IndexSearch.filter(memoryIndex, query, exclusions)`；关键词搜索只保留排名最高的 2000 个候选，不再收集全部命中后排序
3. 后台排序后更新表格；**不**每键击写库。空关键词仍显示全部过滤结果
4. 新输入、清空数据库或切换目录时取消过期搜索/排序；遍历与排序定期检查取消，代际检查阻止旧结果覆盖新结果

关键词搜索的候选空间为 O(k)，排名计算为 O(n log k)，其中 k 为结果上限。没有新增常驻小写名称缓存；表格以整数偏移表示显示顺序，避免额外保留一份完整的 `FileEntry` 数组。

## 平台差异

| 能力 | macOS | iOS |
|------|-------|-----|
| Go 引擎 | ✅ 默认 | ❌ |
| Swift 引擎 | ✅ 可选 | ✅ 唯一 |
| 默认根目录 | 用户主目录 | 无（需选择） |
| 打开访达/文件 | NSWorkspace | 受限 |
| 安全作用域目录 | 可选 | 必需（FolderPicker） |

## JSON 契约

`scanner/internal/types` 与 `Shared/Models.swift` 字段名保持一致，便于双引擎对比与迁移。

主要类型：`FileEntry`、`ScanResult`、`FileGroup`。
