import SwiftUI
#if os(macOS)
import AppKit
#endif
#if os(iOS)
import UIKit
#endif

/// Everything-inspired: search box + dense result table + status bar.
struct ContentView: View {
    @StateObject private var model = AppModel()
    @FocusState private var searchFocused: Bool
    @State private var selectedPath: String?
    @State private var confirmClearDatabase = false
    @State private var showCustomExtSheet = false
    @State private var customExtDraft = ""
    @State private var customExtError: String?
    @State private var columns = TableColumnWidths.load()
    @State private var resizeStart: CGFloat?

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy/MM/dd HH:mm"
        return f
    }()

    var body: some View {
        VStack(spacing: 0) {
            topBar
            GeometryReader { geo in
                let tableWidth = max(geo.size.width, columns.total)
                ScrollView(.horizontal, showsIndicators: true) {
                    VStack(spacing: 0) {
                        columnHeader
                        resultsTable
                    }
                    .frame(width: tableWidth, alignment: .leading)
                }
            }
            statusBar
        }
        .background(Color.gogoWindowBackground)
        .frame(minWidth: 900, minHeight: 560)
        .alert("清空数据库？", isPresented: $confirmClearDatabase) {
            Button("取消", role: .cancel) {}
            Button("清空", role: .destructive) {
                model.clearCache()
                selectedPath = nil
            }
        } message: {
            Text("删除全部搜索历史与缓存。\n\(model.databasePath)")
        }
        .sheet(isPresented: $showCustomExtSheet) {
            customExtSheet
        }
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                searchFocused = true
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .gogoPickFolder)) { _ in
            model.pickFolder()
        }
        .onReceive(NotificationCenter.default.publisher(for: .gogoRunScan)) { _ in
            model.runScanNow(forceRefresh: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: .gogoForceRefresh)) { _ in
            model.runScanNow(forceRefresh: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: .gogoClearDatabase)) { _ in
            confirmClearDatabase = true
        }
        .onChange(of: model.query) { _, _ in
            selectedPath = nil
        }
        #if os(iOS)
        .sheet(isPresented: $model.isPresentingFolderPicker) {
            FolderPicker { url in
                model.applyPickedFolder(url)
            }
        }
        #endif
    }

    // MARK: - Top (Everything search box)

    private var topBar: some View {
        HStack(spacing: 8) {
            Button(action: model.pickFolder) {
                HStack(spacing: 6) {
                    Image(systemName: "folder.fill")
                        .foregroundStyle(Color.accentColor)
                    Text(model.rootDisplayName)
                        .lineLimit(1)
                        .frame(maxWidth: 140, alignment: .leading)
                    Image(systemName: "chevron.down")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.gogoControlBackground, in: RoundedRectangle(cornerRadius: 5))
            }
            .buttonStyle(.plain)
            .help(model.rootPath)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField(model.mode.placeholder, text: $model.query)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                    .onSubmit {
                        if let path = selectedPath {
                            model.openContainingFolder(path)
                        } else {
                            model.runScanNow(forceRefresh: true)
                        }
                    }
                if model.isScanning {
                    ProgressView()
                        .controlSize(.small)
                } else if !model.query.isEmpty {
                    Button {
                        model.query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.gogoTextBackground, in: RoundedRectangle(cornerRadius: 5))
            .overlay(
                RoundedRectangle(cornerRadius: 5)
                    .strokeBorder(searchFocused ? Color.accentColor.opacity(0.7) : Color.gogoSeparator, lineWidth: 1)
            )

            Button {
                model.forceRebuildIndex()
            } label: {
                HStack(spacing: 4) {
                    if model.isIndexing {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                    }
                    Text(model.isIndexing ? "正在建索引…" : "强制建立索引")
                }
            }
            .buttonStyle(.borderless)
            .help("重新扫描当前目录并建立索引")
            .disabled(model.isIndexing || model.root == nil)

            filterMenu

            Menu {
                Toggle("优先读缓存", isOn: $model.preferCache)
                #if os(macOS)
                Toggle("Swift 引擎", isOn: $model.useSwiftEngine)
                Button("打开数据库位置") { model.revealDatabase() }
                #endif
                Divider()
                Button("清空数据库…", role: .destructive) { confirmClearDatabase = true }
                if !model.history.isEmpty {
                    Divider()
                    Menu("最近搜索") {
                        ForEach(model.history.prefix(15)) { item in
                            Button(item.title) { model.openCached(item) }
                        }
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .frame(width: 28)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.gogoWindowBackground)
        .overlay(alignment: .bottom) {
            Divider()
        }
    }

    private var filterMenu: some View {
        Menu {
            Toggle("排除文件夹", isOn: $model.filter.excludeFolders)
            Toggle("排除文件", isOn: $model.filter.excludeFiles)
            Divider()
            Text("大文件搜索")
            ForEach(LargeFileThreshold.allCases) { threshold in
                Button {
                    var next = model.filter
                    next.largeFileThreshold = threshold
                    model.filter = next
                } label: {
                    HStack {
                        Text(threshold == .off ? "关闭" : threshold.title)
                        if model.filter.largeFileThreshold == threshold {
                            Spacer()
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
            Divider()
            Text("排除类型")
            ForEach(FileKind.allCases) { kind in
                Toggle(kind.title, isOn: Binding(
                    get: { model.filter.excludedKinds.contains(kind) },
                    set: { on in
                        var next = model.filter
                        if on {
                            next.excludedKinds.insert(kind)
                        } else {
                            next.excludedKinds.remove(kind)
                        }
                        model.filter = next
                    }
                ))
            }
            Divider()
            Text("自定义后缀")
            ForEach(model.filter.excludedExtensions.sorted(), id: \.self) { ext in
                Button {
                    model.removeExcludedExtension(ext)
                } label: {
                    HStack {
                        Text(ext)
                        Spacer()
                        Image(systemName: "minus.circle")
                    }
                }
            }
            Button("添加后缀…") {
                customExtDraft = ""
                customExtError = nil
                showCustomExtSheet = true
            }
            if model.filter.isActive {
                Divider()
                Button("清除过滤") { model.clearFilter() }
            }
        } label: {
            Image(systemName: model.filter.isActive
                  ? "line.3.horizontal.decrease.circle.fill"
                  : "line.3.horizontal.decrease.circle")
                .foregroundStyle(model.filter.isActive ? Color.accentColor : .primary)
        }
        .menuStyle(.borderlessButton)
        .help(model.filter.isActive ? model.filter.summary : "过滤：排除、大文件或自定义后缀")
        .frame(width: 28)
    }

    private var customExtSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("排除自定义后缀")
                .font(.headline)
            Text("例如 png、.log、*.tmp，匹配该后缀的文件将从结果中排除。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            TextField("后缀，如 png", text: $customExtDraft)
                .textFieldStyle(.roundedBorder)
                .onSubmit { submitCustomExt() }

            if let customExtError {
                Text(customExtError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            if !model.filter.excludedExtensions.isEmpty {
                Text("已排除")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                FlowExtChips(
                    extensions: model.filter.excludedExtensions.sorted(),
                    onRemove: model.removeExcludedExtension
                )
            }

            HStack {
                Spacer()
                Button("取消") { showCustomExtSheet = false }
                    .keyboardShortcut(.cancelAction)
                Button("添加") { submitCustomExt() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(customExtDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 360)
    }

    private func submitCustomExt() {
        let raw = customExtDraft
        guard model.addExcludedExtension(raw) else {
            customExtError = "后缀无效，请输入如 png 或 .log"
            return
        }
        customExtDraft = ""
        customExtError = nil
        showCustomExtSheet = false
    }

    // MARK: - Column header (Everything table)

    private var columnHeader: some View {
        ColumnBand(columns: columns, height: TableMetrics.headerHeight) {
            sortHeaderLabel(.name)
        } path: {
            sortHeaderLabel(.path)
        } size: {
            sortHeaderLabel(.size)
        } date: {
            sortHeaderLabel(.date)
        } divider: { column in
            resizeHandle(for: column)
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(.secondary)
        .background(Color.gogoControlBackground)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.gogoSeparator)
                .frame(height: 1)
        }
    }

    private func sortHeaderLabel(_ column: ResultSort) -> some View {
        Button {
            model.toggleSort(column)
        } label: {
            HStack(spacing: 4) {
                Text(column.title)
                if model.sort == column {
                    Image(systemName: model.sortAscending ? "chevron.up" : "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                }
                if column != .size {
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, TableMetrics.cellPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: column == .size ? .trailing : .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func resizeHandle(for column: TableColumnWidths.Column) -> some View {
        ColumnDivider(height: TableMetrics.headerHeight, interactive: true)
            #if os(macOS)
            .onHover { hovering in
                if hovering {
                    NSCursor.resizeLeftRight.push()
                } else {
                    NSCursor.pop()
                }
            }
            #endif
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { value in
                        if resizeStart == nil {
                            resizeStart = columns.width(for: column)
                        }
                        guard let start = resizeStart else { return }
                        columns.setWidth(start + value.translation.width, for: column)
                    }
                    .onEnded { _ in
                        resizeStart = nil
                        columns.save()
                    }
            )
            .help("拖动调整列宽")
    }

    // MARK: - Results

    private var resultsTable: some View {
        Group {
            let files = model.displayedFiles
            if files.isEmpty {
                emptyPane
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(spacing: 0) {
                        ForEach(files.indices.lazy.map { (offset: $0, element: files[$0]) }, id: \.element.id) { index, file in
                            EverythingRow(
                                file: file,
                                dateText: dateText(file),
                                columns: columns,
                                isSelected: selectedPath == file.path,
                                zebra: index % 2 == 1
                            )
                            .onTapGesture(count: 2) {
                                model.openContainingFolder(file.path)
                            }
                            .simultaneousGesture(
                                TapGesture().onEnded {
                                    selectedPath = file.path
                                }
                            )
                            .contextMenu {
                                Button("打开") { model.openItem(file.path) }
                                Button("打开所在文件夹") { model.openContainingFolder(file.path) }
                                Divider()
                                Button("拷贝完整路径") { copy(file.path) }
                                Button("拷贝文件名") { copy(file.name) }
                            }
                        }
                    }
                }
            }
        }
    }

    private var emptyPane: some View {
        VStack(spacing: 10) {
            Spacer()
            if model.isIndexing {
                ProgressView("正在建立索引…")
            } else if model.isScanning {
                ProgressView("正在搜索…")
            } else if model.result != nil {
                Text("无结果")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                Text("换个关键词试试")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            } else {
                Text("输入关键词开始搜索")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                Text(PlatformSupport.supportsHomeIndexing
                     ? "首次会建立索引，之后即时出结果"
                     : "请先选择可访问的文件夹（文件 App）")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Status (Everything bottom bar)

    private var statusBar: some View {
        HStack(spacing: 12) {
            if let err = model.errorMessage {
                Text(err)
                    .foregroundStyle(.red)
            } else if model.isIndexing {
                Text("正在建立索引…")
                    .foregroundStyle(.orange)
            } else if model.isSorting {
                Text("正在排序…")
                    .foregroundStyle(.orange)
            } else {
                let n = model.displayedFiles.count
                if model.indexCount > 0, n < model.indexCount {
                    Text("显示 \(n) / 索引 \(model.indexCount)")
                        .monospacedDigit()
                } else {
                    Text(n == 0 ? "0 个对象" : "\(n) 个对象")
                        .monospacedDigit()
                }
                if model.filter.isActive {
                    Text(model.filter.summary)
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                }
                if model.indexCount > 0 {
                    Text("索引 \(model.indexCount)")
                        .foregroundStyle(.secondary)
                }
                if let r = model.result {
                    Text(r.elapsed)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Text(model.rootPath)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .truncationMode(.middle)
            if let note = model.statusNote {
                Text(note)
                    .foregroundStyle(.tertiary)
            }
        }
        .font(.system(size: 11))
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Color.gogoWindowBackground)
        .overlay(alignment: .top) { Divider() }
    }

    private func dateText(_ file: FileEntry) -> String {
        guard file.modTime > 0 else { return "—" }
        return Self.dateFormatter.string(from: file.modifiedDate)
    }

    private func copy(_ s: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
        #else
        UIPasteboard.general.string = s
        #endif
    }
}

/// Simple chip row for custom excluded extensions.
private struct FlowExtChips: View {
    let extensions: [String]
    let onRemove: (String) -> Void

    var body: some View {
        FlexibleExtWrap(extensions: extensions, onRemove: onRemove)
    }
}

private struct FlexibleExtWrap: View {
    let extensions: [String]
    let onRemove: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(extensions, id: \.self) { ext in
                HStack(spacing: 4) {
                    Text(ext)
                        .font(.caption.monospaced())
                    Button {
                        onRemove(ext)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("移除 \(ext)")
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.gogoControlBackground, in: Capsule())
            }
        }
    }
}

// MARK: - Table metrics / shared column band

private enum TableMetrics {
    static let headerHeight: CGFloat = 22
    static let rowHeight: CGFloat = 22
    static let dividerSlot: CGFloat = 7
    static let dividerLine: CGFloat = 1
    static let cellPadding: CGFloat = 8
}

/// Shared column geometry for header + data rows so dividers stay aligned.
private struct ColumnBand<Name: View, Path: View, Size: View, DateCol: View, DividerView: View>: View {
    let columns: TableColumnWidths
    let height: CGFloat
    @ViewBuilder var name: () -> Name
    @ViewBuilder var path: () -> Path
    @ViewBuilder var size: () -> Size
    @ViewBuilder var date: () -> DateCol
    @ViewBuilder var divider: (TableColumnWidths.Column) -> DividerView

    var body: some View {
        HStack(spacing: 0) {
            name()
                .frame(width: columns.name, height: height, alignment: .leading)
            divider(.name)
            path()
                .frame(width: columns.path, height: height, alignment: .leading)
            divider(.path)
            size()
                .frame(width: columns.size, height: height, alignment: .trailing)
            divider(.size)
            date()
                .frame(width: columns.date, height: height, alignment: .leading)
            Spacer(minLength: 0)
        }
        .frame(height: height)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ColumnDivider: View {
    var height: CGFloat
    var interactive: Bool = false

    var body: some View {
        ZStack {
            Rectangle()
                .fill(Color.primary.opacity(0.22))
                .frame(width: TableMetrics.dividerLine, height: height)
        }
        .frame(width: TableMetrics.dividerSlot, height: height)
        .contentShape(Rectangle())
    }
}

// MARK: - Column widths

struct TableColumnWidths: Equatable, Codable {
    enum Column: String, CaseIterable {
        case name, path, size, date
    }

    var name: CGFloat = 240
    var path: CGFloat = 420
    var size: CGFloat = 96
    var date: CGFloat = 140

    var total: CGFloat {
        name + path + size + date + TableMetrics.dividerSlot * 3
    }

    private static let defaultsKey = "gogo.tableColumnWidths"
    private static let minWidths: [Column: CGFloat] = [
        .name: 80, .path: 120, .size: 64, .date: 100,
    ]
    private static let maxWidths: [Column: CGFloat] = [
        .name: 1200, .path: 2000, .size: 220, .date: 280,
    ]

    func width(for column: Column) -> CGFloat {
        switch column {
        case .name: return name
        case .path: return path
        case .size: return size
        case .date: return date
        }
    }

    mutating func setWidth(_ value: CGFloat, for column: Column) {
        let lo = Self.minWidths[column] ?? 60
        let hi = Self.maxWidths[column] ?? 2000
        let clamped = min(max(value, lo), hi)
        switch column {
        case .name: name = clamped
        case .path: path = clamped
        case .size: size = clamped
        case .date: date = clamped
        }
    }

    static func load() -> TableColumnWidths {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode(TableColumnWidths.self, from: data) else {
            return TableColumnWidths()
        }
        return decoded
    }

    func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        UserDefaults.standard.set(data, forKey: Self.defaultsKey)
    }
}

// MARK: - Row

private struct EverythingRow: View {
    let file: FileEntry
    let dateText: String
    let columns: TableColumnWidths
    let isSelected: Bool
    var zebra: Bool = false

    var body: some View {
        ColumnBand(columns: columns, height: TableMetrics.rowHeight) {
            HStack(spacing: 6) {
                Image(systemName: file.isDir ? "folder.fill" : "doc")
                    .font(.system(size: 11))
                    .foregroundStyle(file.isDir ? Color.accentColor : .secondary)
                    .frame(width: 14)
                Text(file.name)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(file.path)
            }
            .padding(.horizontal, TableMetrics.cellPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        } path: {
            Text(file.parentPath)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(file.parentPath)
                .padding(.horizontal, TableMetrics.cellPadding)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        } size: {
            Text(file.isDir ? "" : ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .padding(.horizontal, TableMetrics.cellPadding)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
        } date: {
            Text(dateText)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .padding(.horizontal, TableMetrics.cellPadding)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        } divider: { _ in
            ColumnDivider(height: TableMetrics.rowHeight)
        }
        .font(.system(size: 12))
        .background(rowBackground)
        .contentShape(Rectangle())
    }

    private var rowBackground: Color {
        if isSelected {
            return Color.accentColor.opacity(0.22)
        }
        return zebra ? Color.primary.opacity(0.04) : Color.clear
    }
}
