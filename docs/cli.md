# CLI 参考（gogo-scan）

```bash
./scripts/build-scanner.sh
./bin/gogo-scan [选项]
```

## 选项

| 选项 | 默认 | 说明 |
|------|------|------|
| `-mode` | `name` | `name` \| `index`（另有历史 `category` / `duplicate`） |
| `-root` | （必填） | 扫描根目录 |
| `-query` | `""` | 名称 / 后缀查询（name 模式） |
| `-max-depth` | `20` | 最大目录深度 |
| `-limit` | `1000` | name 模式结果上限 |
| `-out` | | index 模式：写出 TSV 路径（App 快路径） |
| `-db` | Application Support | SQLite 路径 |
| `-no-db` | false | 不写 SQLite |
| `-use-cache` | false | 有缓存则直接返回 |
| `-clear-db` | false | 清空数据库后退出 |

## 示例

### 文件名搜索

```bash
./bin/gogo-scan -mode name -root ~/Documents -query report
./bin/gogo-scan -mode name -root ~/Pictures -query .png -no-db
```

### 建立索引（TSV，供 App / 调试）

```bash
./bin/gogo-scan -mode index -root ~/Documents -out /tmp/gogo.tsv -no-db
```

TSV 列：`path`、`name`、`ext`、`is_dir`、`size`、`mod_time`。

### 建立索引（写入 SQLite）

```bash
./bin/gogo-scan -mode index -root ~/Documents
```

### 缓存

```bash
./bin/gogo-scan -mode name -root ~/Documents -query report
./bin/gogo-scan -mode name -root ~/Documents -query report -use-cache
./bin/gogo-scan -clear-db
```

## 输出

成功时 stdout 为一行 JSON（`ScanResult`），含 `mode`、`root`、`count`、`elapsed`、`files` / `groups`、`error`。

非 0 退出码表示参数错误或扫描失败。

## 遍历策略（index / name）

- 并发 worker 池 `ReadDir`
- 跳过隐藏项（`.` 开头）
- 跳过重目录：`node_modules`、`.git`、`Library`、`build`、`dist` 等
- `.app` / `.framework` 等包：索引包本身，不递归内部
- index 模式会 `Stat` 以填充大小与修改时间
