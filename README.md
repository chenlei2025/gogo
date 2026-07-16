# Gogo — macOS / iOS 文件搜索。
安装别人的太啰嗦，直接用AI生成了一个，不经常用，暂时够用。

SwiftUI 多平台界面 + Go 扫描引擎（macOS），最终目的是做一个windows的 [Everything](https://www.voidtools.com/)，现在还在初始阶段，bug好多，还有很多功能没实现。

## 一键运行

```bash
./run          # macOS：编译并打开 App
./run ios      # 编译 iOS Simulator 产物
```

```bash
./scripts/build-scanner.sh
./bin/gogo-scan -mode name -root ~/Documents -query report
```

## 文档

完整说明见 **[docs/](docs/README.md)**：

- [用户指南](docs/user-guide.md) — 搜索、过滤、快捷键
- [架构说明](docs/architecture.md) — 模块与数据流
- [开发指南](docs/development.md) — 编译与调试
- [CLI 参考](docs/cli.md) — `gogo-scan` 参数
- [多平台](docs/platforms.md) — macOS / iPhone / iPad

## 目录结构

```
gogo/
├── docs/                    # 项目文档
├── scanner/                 # Go 扫描器
├── macos/Gogo/Gogo/
│   ├── Shared/              # 共享代码
│   ├── macOS/               # Go 引擎
│   └── iOS/                 # 文件夹选择器
├── bin/gogo-scan
├── scripts/
└── run
```

## 权限说明

开发阶段 macOS 关闭了 Hardened Runtime / App Sandbox，便于扫任意用户目录。上架需沙盒 + 用户授权目录访问。

License
And of course:


MIT: https://rem.mit-license.org
