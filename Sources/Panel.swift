import SwiftUI

enum Layout {
    static let width: CGFloat = 590
    static let preview: CGFloat = 326
    static let height: CGFloat = 466
    static let radius: CGFloat = 20
    static let defaultSize = NSSize(width: width, height: height)
    static let widthRange: ClosedRange<CGFloat> = 530...1000
    static let heightRange: ClosedRange<CGFloat> = 390...900

    static func boundedSize(_ size: NSSize) -> NSSize {
        NSSize(
            width: min(widthRange.upperBound, max(widthRange.lowerBound, size.width.rounded())),
            height: min(heightRange.upperBound, max(heightRange.lowerBound, size.height.rounded()))
        )
    }
}

struct Glass: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = context.environment.colorScheme == .dark ? .hudWindow : .popover
    }
}

struct Keycap: View {
    let keys: String

    init(_ keys: String) {
        self.keys = keys
    }

    var body: some View {
        Text(keys)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.primary.opacity(0.78))
            .padding(.horizontal, 6)
            .frame(minWidth: 25, minHeight: 20)
            .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 5))
            .overlay {
                RoundedRectangle(cornerRadius: 5).stroke(.primary.opacity(0.09))
            }
    }
}

struct SourceIcon: View {
    let clip: Clip
    var size: CGFloat = 26
    private static let icons: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 48
        return cache
    }()

    private var icon: NSImage? {
        guard let bundle = clip.bundle else { return nil }
        if let image = Self.icons.object(forKey: bundle as NSString) { return image }
        let workspace = NSWorkspace.shared
        guard let path = workspace.urlForApplication(withBundleIdentifier: bundle)?.path else {
            return nil
        }
        let image = workspace.icon(forFile: path)
        Self.icons.setObject(image, forKey: bundle as NSString)
        return image
    }

    var body: some View {
        Group {
            if let icon {
                Image(nsImage: icon).resizable().scaledToFit()
            } else {
                Image(systemName: clip.kind.symbol)
                    .font(.system(size: size * 0.6))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
    }
}

struct HistoryRow: View {
    @ObservedObject var model: PanelModel
    let clip: Clip
    let index: Int
    @Environment(\.colorScheme) var scheme
    @State private var hovering = false

    private var relative: String {
        let minutes = Int(-clip.date.timeIntervalSinceNow / 60)
        if minutes < 1 { return "刚刚" }
        if minutes < 60 { return "\(minutes) 分钟前" }
        if minutes < 1440 { return "\(minutes / 60) 小时前" }
        return clip.date.formatted(.dateTime.month().day())
    }

    private var highlight: Color {
        if model.selectedID == clip.id || model.marked.contains(clip.id) {
            return model.style.tint.opacity(scheme == .dark ? 0.30 : 0.16)
        }
        return hovering ? .primary.opacity(0.055) : .clear
    }

    var body: some View {
        HStack(spacing: 10) {
            if model.style.icons {
                Group {
                    if clip.kind == .image {
                        ClipThumbnail(clip: clip, pixels: 100)
                            .frame(width: 36, height: 26)
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                    } else {
                        SourceIcon(clip: clip)
                    }
                }
                .frame(width: 36)
                .help(clip.source)
            }
            Text(titleText)
                .font(.system(size: model.style.fontSize, weight: .regular))
                .lineLimit(1)
                .truncationMode(clip.kind == .file ? .middle : .tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            if clip.isTemporary {
                Image(systemName: "lock.fill")
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                    .help("临时保留，不写入历史存档")
            } else {
                Button {
                    model.favorite(clip)
                } label: {
                    Image(systemName: clip.favorite ? "star.fill" : "star")
                        .foregroundStyle(clip.favorite ? Color.orange : .secondary)
                }
                .help("切换收藏  ⌘D")
                .opacity(clip.favorite || hovering ? 1 : 0)
                .allowsHitTesting(clip.favorite || hovering)
                .frame(width: 16)
            }
            if !clip.isTemporary, let tag = clip.tags?.first {
                Text("#" + tag)
                    .font(.caption)
                    .foregroundStyle(model.style.tint)
                    .lineLimit(1)
                    .frame(maxWidth: 68)
            }
            if model.style.time {
                Text(relative)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(width: 78, alignment: .trailing)
            }
            Group {
                if let order = model.marked.firstIndex(of: clip.id) {
                    Text("\(order + 1)")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 25, height: 20)
                        .background(Color.accentColor, in: Capsule())
                } else if let slot = clip.shortcutSlot {
                    Keycap("⌃\(slot)")
                } else if index < 9 {
                    Keycap("⌘\(index + 1)")
                } else {
                    Color.clear
                }
            }
            .frame(width: 42, height: 21)
        }
        .padding(.horizontal, 10)
        .frame(height: model.style.lineHeight)
        .background(highlight, in: RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(count: 2) {
            if !NSEvent.modifierFlags.contains(.command) { model.use(clip) }
        }
        .simultaneousGesture(
            TapGesture().onEnded {
                if NSEvent.modifierFlags.contains(.command) {
                    model.mark(clip)
                } else {
                    model.selectedID = clip.id
                }
            }
        )
        .onDrag { dragItem() }
        .contextMenu {
            Button("复制") { model.use(clip, copyOnly: true) }
            if clip.isTemporary {
                Button("查看预览") {
                    model.selectedID = clip.id
                    if !model.expanded { model.togglePreview() }
                }
            } else if clip.editable {
                if clip.kind == .snippet {
                    Button("编辑片段") { model.beginSnippet(clip) }
                } else {
                    Button("编辑内容") { model.edit(clip.text, title: "编辑内容") }
                    Button("存为常用片段") { model.beginSnippet(clip) }
                }
                Button(model.marked.contains(clip.id) ? "取消选择" : "加入多选") { model.mark(clip) }
            } else if clip.kind == .image {
                Button("识别图片文字") { model.recognize(clip) }
                Button("加入拼图 / 取消选择") { model.mark(clip) }
            }
            if !clip.isTemporary && [.text, .link, .image].contains(clip.kind) {
                Button("生成文件…") {
                    model.selectedID = clip.id
                    model.run(.exportFile)
                }
                if clip.editable {
                    Button("拆分并顺序粘贴…") {
                        model.selectedID = clip.id
                        model.run(.split)
                    }
                }
            }
            if clip.kind == .file {
                Button("复制文件名") {
                    model.selectedID = clip.id
                    model.run(.filenames)
                }
            }
            if clip.kind == .link && !clip.isTemporary {
                Button("净化链接") {
                    model.selectedID = clip.id
                    model.run(.cleanLink)
                }
            }
            if clip.kind != .snippet && !clip.isTemporary {
                Button("设置标签") {
                    model.selectedID = clip.id
                    model.run(.tags)
                }
            }
            if !clip.isTemporary {
                Button(clip.favorite ? "取消收藏" : "收藏") { model.favorite(clip) }
            }
            Divider()
            if !clip.isTemporary {
                Button("删除", role: .destructive) { model.remove(clip) }
            }
            if clip.kind != .snippet {
                Button("立即删除（不可撤销）", role: .destructive) { model.remove(clip, allowUndo: false) }
            }
        }
    }
}

// 以只读索引访问当前快照，移动选中行时不再复制整个枚举数组。
private struct IndexedRows: RandomAccessCollection {
    let rows: [Clip]
    var startIndex: Int { rows.startIndex }
    var endIndex: Int { rows.endIndex }

    subscript(index: Int) -> (offset: Int, element: Clip) {
        (index, rows[index])
    }
}

struct HistoryList: View {
    @ObservedObject var model: PanelModel

    var body: some View {
        let rows = model.results
        if model.searching && rows.isEmpty {
            Text("正在搜索…")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if rows.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: model.query.isEmpty ? model.category.symbol : "magnifyingglass")
                    .font(.system(size: 32, weight: .light))
                    .foregroundStyle(.tertiary)
                if model.category == .snippet && model.query.isEmpty {
                    Button("＋ 新建常用片段") { model.beginSnippet() }
                        .foregroundStyle(model.style.tint)
                    Button("从 JSON 导入") { model.exchangeSnippets(importing: true) }
                }
                Text(emptyTitle).font(.system(size: 15, weight: .medium))
                Text(emptyDetail).font(.system(size: 13)).foregroundStyle(.secondary)
                if !model.query.isEmpty {
                    Button("清除搜索  Esc") { model.query = "" }
                        .foregroundStyle(model.style.tint)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(IndexedRows(rows: rows), id: \.element.id) { index, clip in
                            // 每条记录对应一个懒加载子视图；只为可见条目计算日期分组。
                            VStack(alignment: .leading, spacing: 2) {
                                if index == 0 || startsSection(clip, after: rows[index - 1]) {
                                    Text(section(clip))
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                }
                                HistoryRow(model: model, clip: clip, index: index)
                            }
                            .id(clip.id)
                            .onAppear {
                                if index == model.results.count - 1 { model.loadNextPage() }
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                }
                .onReceive(NotificationCenter.default.publisher(for: .restoreSelection)) { _ in
                    if let id = model.selectedID { proxy.scrollTo(id, anchor: rows.first?.id == id ? .top : nil) }
                }
                .onChange(of: model.selectedID) { _, id in
                    if let id { proxy.scrollTo(id, anchor: rows.first?.id == id ? .top : nil) }
                }
            }
        }
    }

    func startsSection(_ clip: Clip, after previous: Clip) -> Bool {
        if clip.kind == .snippet { return section(clip) != section(previous) }
        return !Calendar.current.isDate(clip.date, inSameDayAs: previous.date)
    }

    func section(_ clip: Clip) -> String {
        if clip.kind == .snippet { return clip.favorite ? "常用" : clip.source }
        return day(clip.date)
    }

    func day(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return "今天" }
        if Calendar.current.isDateInYesterday(date) { return "昨天" }
        return date.formatted(.dateTime.year().month().day())
    }

    var emptyTitle: String {
        if !model.query.isEmpty { return "没有匹配的记录" }
        if model.category == .snippet { return "保存常用回复、代码模板和提示词" }
        if model.paused { return "记录已暂停" }
        return model.category == .all ? "还没有复制记录" : "暂无\(model.category.rawValue)记录"
    }

    var emptyDetail: String {
        if !model.query.isEmpty { return "试试其他关键词，或切换到「全部」" }
        if model.category == .snippet { return "⌘N 创建片段，⌘K 管理导入和导出" }
        if model.paused { return "在设置中恢复记录，继续收集新内容" }
        if model.category == .favorite { return "选中一条记录，按 ⌘D 收藏" }
        return "按 ⌘C 复制文本、图片或文件后，就会出现在这里"
    }
}

struct DetailStyle: LabeledContentStyle {
    var muted = false

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 12) {
            configuration.label.foregroundStyle(muted ? Color.secondary : .primary)
            Spacer(minLength: 4)
            configuration.content
        }
    }
}

struct Preview: View {
    @ObservedObject var model: PanelModel
    let clip: Clip

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(model.insight?.title ?? (clip.kind == .text ? "文本预览" : clip.title))
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                Spacer()
                Button {
                    model.favorite(clip)
                } label: {
                    Image(systemName: clip.favorite ? "star.fill" : "star")
                        .foregroundStyle(clip.favorite ? Color.orange : .secondary)
                        .font(.system(size: 16))
                }
                .help("切换收藏  ⌘D")
            }
            Group {
                if clip.kind == .image {
                    ClipThumbnail(clip: clip, pixels: 720)
                        .id(clip.id)
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if clip.payload != nil {
                    LongTextPreview(clip: clip).id(clip.id)
                } else {
                    ScrollView(showsIndicators: false) {
                        let content = previewText
                        let short = String(content.prefix(12000)) + (content.count > 12000 ? "…" : "")
                        Group {
                            if case .json = model.insight {
                                CodePreview(content: short, json: true)
                            } else if short.range(
                                of: #"(?i)^\s*(SELECT|INSERT|UPDATE|DELETE)\b"#, options: .regularExpression) != nil
                            {
                                CodePreview(content: short, json: false)
                            } else {
                                Text(short)
                            }
                        }
                        .font(.system(size: 13, design: model.insight == nil ? .default : .monospaced))
                        .lineSpacing(4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(12)
                    .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 9))
                }
            }
            if let info = model.insight {
                HStack {
                    if case .color(let value) = info {
                        RoundedRectangle(cornerRadius: 5)
                            .fill(
                                Color(
                                    red: Double(value >> 16) / 255,
                                    green: Double(value >> 8 & 255) / 255,
                                    blue: Double(value & 255) / 255
                                )
                            )
                            .frame(width: 40, height: 22)
                    }
                    Button(info.action) { model.run(.convert) }
                        .foregroundStyle(Color.accentColor)
                }
            } else if clip.kind == .image {
                Button {
                    model.recognize(clip)
                } label: {
                    Label("识别图片文字", systemImage: "text.viewfinder")
                }
                .foregroundStyle(Color.accentColor)
            }
            VStack(spacing: 6) {
                if let dimensions = clip.dimensions {
                    LabeledContent("尺寸", value: dimensions)
                }
                if clip.kind == .file {
                    LabeledContent("文件", value: "\(clip.files.count) 项")
                } else if clip.kind == .image {
                    LabeledContent(
                        "大小",
                        value: ByteCountFormatter.string(
                            fromByteCount: Int64(clip.size),
                            countStyle: .file
                        ))
                } else if clip.textBytes > Clip.inlineLimit {
                    LabeledContent("原文大小", value: ByteCountFormatter.string(
                        fromByteCount: Int64(clip.textBytes), countStyle: .file
                    ))
                } else {
                    LabeledContent("字符数", value: "\(clip.text.count)")
                }
                LabeledContent("来源") {
                    HStack(spacing: 4) {
                        SourceIcon(clip: clip, size: 17)
                        Text(clip.source)
                    }
                }
                LabeledContent("时间", value: clip.date.formatted(date: .abbreviated, time: .shortened))
            }
            .font(.system(size: 12))
            .labeledContentStyle(DetailStyle(muted: true))
        }
        .padding(18)
        .frame(maxHeight: .infinity)
    }
}

extension Preview {
    var previewText: String {
        if clip.kind == .file { return clip.files.map(\.path).joined(separator: "\n\n") }
        guard let info = model.insight else { return clip.preview }
        switch info {
        case .json, .link: return info.value
        case .timestamp, .color: return clip.text + "\n\n" + info.value
        }
    }
}

struct PanelContent: View {
    @ObservedObject var model: PanelModel
    @FocusState private var searchFocused: Bool
    @State private var hoveredCategory: Category?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var categorySelection
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 0) {
            if model.welcome {
                WelcomeContent(model: model)
            } else if let page = model.page {
                ToolContent(model: model).id(page)
            } else if model.settings {
                SettingsContent(model: model)
            } else {
                header
                Divider()
                HStack(spacing: 0) {
                    HistoryList(model: model)
                        .id(model.category)
                        .disabled(model.searching)
                        .allowsHitTesting(!model.searching)
                        .frame(maxWidth: .infinity)
                    if model.expanded {
                        Divider()
                        Group {
                            if let clip = model.selected, let deadline = clip.sensitiveUntil {
                                VStack(spacing: 12) {
                                    Image(systemName: "lock.shield").font(.title)
                                    Text("敏感内容").font(.headline)
                                    if model.revealedID == clip.id && deadline > Date() {
                                        ScrollView {
                                            Text(String(clip.preview.prefix(4096))).privacySensitive()
                                        }
                                    } else {
                                        Text("按住 ⌥ 临时查看，松开隐藏")
                                    }
                                    Text("仅在内存保留 · \(deadline.formatted(date: .omitted, time: .standard)) 清除")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .padding(18)
                            } else if let clip = model.selected {
                                Preview(model: model, clip: clip).id(clip.id)
                                    .disabled(model.searching)
                            } else {
                                Text("选择记录以预览").foregroundStyle(.secondary)
                            }
                        }
                        .frame(width: Layout.preview - 1)
                        .frame(maxHeight: .infinity)
                        .background(.primary.opacity(0.018))
                    }
                }
                .frame(maxHeight: .infinity)
                if model.style.footer || !model.notice.isEmpty || model.deletion != nil || model.sequence != nil {
                    Divider()
                    footer.disabled(model.searching)
                }
            }
        }
        .buttonStyle(.plain)
        .scrollIndicators(.hidden)
        .tint(model.style.tint)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if model.style.solid {
                Color(nsColor: .windowBackgroundColor)
            } else {
                Glass()
                    .overlay {
                        LinearGradient(
                            colors: scheme == .dark
                                ? [
                                    Color(red: 0.10, green: 0.09, blue: 0.16).opacity(0.55),
                                    Color(red: 0.04, green: 0.05, blue: 0.11).opacity(0.66),
                                ]
                                : [
                                    Color.white.opacity(0.68),
                                    Color(red: 0.89, green: 0.95, blue: 1).opacity(0.57),
                                ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        .opacity(model.style.opacity)
                    }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Layout.radius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Layout.radius, style: .continuous)
                .strokeBorder(.white.opacity(scheme == .dark ? 0.24 : 0.7), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .overlay(alignment: .bottomTrailing) {
            ResizeCorner()
                .frame(width: 22, height: 20)
                .help("拖动调整大小，双击恢复默认大小")
        }
        .onReceive(NotificationCenter.default.publisher(for: .focusSearch)) { _ in
            if model.page == nil && !model.settings { searchFocused = true }
        }
    }

    var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(.secondary)
                    .overlay { DragHandle(onDrag: model.onDrag) }
                    .help("拖动窗口")
                TextField(model.category == .snippet ? "搜索片段、分组或标签…" : "搜索剪贴板历史…", text: $model.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 20))
                    .focused($searchFocused)
                    .onAppear { searchFocused = true }
                if !model.query.isEmpty {
                    Button {
                        model.query = ""
                        searchFocused = true
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                }
                if model.category != .snippet {
                    Button {
                        model.toggleFilters()
                    } label: {
                        Image(systemName: model.showingFilters
                            ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                            .font(.system(size: 17))
                            .foregroundStyle(model.showingFilters ? model.style.tint : Color.primary)
                    }
                    .help("筛选时间、来源、标签与收藏  ⌘F")
                    .accessibilityLabel("显示或清除筛选")
                }
                if model.category == .snippet {
                    Button {
                        model.beginSnippet()
                    } label: {
                        Image(systemName: "plus")
                    }
                    .help("新建片段  ⌘N")
                }
                Button {
                    model.run(.pin)
                } label: {
                    Image(systemName: model.pinned ? "pin.fill" : "pin")
                        .font(.system(size: 15))
                        .foregroundStyle(model.pinned ? Color.accentColor : .secondary)
                }
                .accessibilityLabel(model.pinned ? "取消固定窗口" : "固定窗口")
                .help("固定窗口  ⌘P")
                Button {
                    model.showSettings(true)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "slider.horizontal.3").font(.system(size: 16))
                        Keycap(model.shortcutActive ? model.shortcut.label : "设置快捷键")
                    }
                }
                .accessibilityLabel("偏好设置")
                .help("偏好设置  ⌘,")
            }
            .frame(height: 54)
            .padding(.horizontal, 20)
            if model.showingFilters && model.category != .snippet {
                FilterBar(model: model)
            }
            HStack(spacing: 5) {
                ForEach(Category.allCases, id: \.self) { item in
                    let active = model.category == item
                    Button {
                        model.category = item
                        searchFocused = true
                    } label: {
                        Text(item.rawValue)
                            .font(.system(size: 13, weight: active ? .semibold : .medium))
                            .lineLimit(1)
                            .foregroundStyle(active && scheme == .light ? model.style.tint : .primary)
                            .padding(.horizontal, 10)
                            .frame(height: 26)
                            .background {
                                if active {
                                    Capsule()
                                        .fill(model.style.tint.opacity(scheme == .dark ? 0.30 : 0.14))
                                        .matchedGeometryEffect(id: "active", in: categorySelection)
                                } else if hoveredCategory == item {
                                    Capsule().fill(.primary.opacity(0.06))
                                }
                            }
                            .contentShape(Rectangle())
                    }
                    .accessibilityAddTraits(active ? .isSelected : [])
                    .help("← → 切换分类，搜索时用 ⌘[ 和 ⌘]")
                    .onHover { inside in
                        if inside { hoveredCategory = item } else if hoveredCategory == item { hoveredCategory = nil }
                    }
                }
                Spacer()
                Button {
                    model.togglePreview()
                } label: {
                    Image(systemName: "sidebar.right")
                        .font(.system(size: 16))
                        .foregroundStyle(model.expanded ? Color.accentColor : .secondary)
                        .padding(.trailing, 6)
                }
                .accessibilityLabel(model.expanded ? "收起预览" : "展开预览")
                .help("切换预览  空格 · 搜索时用 ⌥空格")
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: model.category)
            .padding(.horizontal, 15)
            .padding(.bottom, 11)
        }
        .padding(.top, 4)
    }

    var footer: some View {
        HStack(spacing: 8) {
            Image(nsImage: PaperIcon.active)
                .renderingMode(.template)
                .resizable()
                .frame(width: 16, height: 16)
                .accessibilityHidden(true)
            if model.windowSize.width >= 560 || model.expanded {
                Text("ClipLite").font(.system(size: 13, weight: .semibold))
            }
            Divider().frame(height: 14)
            if !model.notice.isEmpty {
                Text(model.notice).lineLimit(1).help(model.notice)
            } else if model.deletion != nil && model.category != .snippet {
                Text("已删除")
                Button(model.undoKeyAvailable ? "撤销 ⌘Z" : "撤销") { model.undoDeletion() }
                    .foregroundStyle(Color.accentColor)
            } else if let queue = model.sequence {
                Button("管理队列  \(queue.progress)  ·  ⌃⌥ V") { model.run(.queue) }
                    .monospacedDigit()
                    .foregroundStyle(model.style.tint)
                Button("结束") { model.stopSequence() }.foregroundStyle(Color.accentColor)
            } else if !model.marked.isEmpty {
                Button("已选 \(model.marked.count) 条 ×") { model.marked.removeAll() }
                    .foregroundStyle(Color.accentColor)
            } else if model.autoPaste && !model.accessibilityGranted && !model.paused {
                Button("授权粘贴…") { model.onRequestAccess?() }
                    .foregroundStyle(Color.accentColor)
                    .help("未授权时回车仅复制。前往「" + PastePermission.current.pane + "」")
            } else {
                Text(model.paused ? "已暂停" : "\(model.resultCount) 条" + (model.category == .snippet ? "片段" : "记录"))
                    .foregroundStyle(model.paused ? Color.orange : .secondary)
            }
            Spacer()
            if model.notice.count < 8 && model.sequence == nil {
                Button {
                    model.showActions()
                } label: {
                    HStack(spacing: 5) {
                        Keycap("⌘ K")
                        Text("操作")
                    }
                }
                if model.canStartSequence {
                    Button {
                        model.startSequence()
                    } label: {
                        HStack(spacing: 5) {
                            Keycap("⌘⇧ J")
                            Text("顺序粘贴")
                        }
                    }
                    .help("按选择顺序，用 ⌃⌥ V 每次粘贴一条")
                } else if model.deletion == nil {
                    Button {
                        model.togglePreview()
                    } label: {
                        HStack(spacing: 5) {
                            Keycap(model.query.isEmpty ? "空格" : "⌥ 空格")
                            Text(model.expanded ? "收起" : "预览")
                        }
                    }
                }
                if model.expanded && model.canPaste {
                    Button {
                        model.useSelection(copyOnly: true)
                    } label: {
                        HStack(spacing: 5) {
                            Keycap("⌘ C")
                            Text("复制")
                        }
                    }
                    .disabled(model.selected == nil)
                }
                Button {
                    model.useSelection()
                } label: {
                    HStack(spacing: 5) {
                        Keycap("↩")
                        Text(model.marked.isEmpty ? (model.canPaste ? "粘贴" : "复制") : "合并")
                    }
                }
                .disabled(model.selected == nil)
            }
        }
        .font(.system(size: 12))
        .lineLimit(1)
        .padding(.leading, 18)
        .padding(.trailing, 22)
        .frame(height: 44)
    }
}

extension Notification.Name {
    static let restoreSelection = Notification.Name("ClipLite.restoreSelection")
    static let focusSearch = Notification.Name("ClipLite.focusSearch")
}
