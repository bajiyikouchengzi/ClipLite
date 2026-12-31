import SwiftUI
import ServiceManagement
import UniformTypeIdentifiers

struct SettingsContent: View {
    @ObservedObject var model: PanelModel
    private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    @State var tab = "通用"
    @State private var cleaning = false
    @State private var login: SMAppService.Status = .notRegistered
    @State private var updatingLogin = false
    @State private var confirmDays: Int?
    @State private var confirmLimit: Int?
    @State private var draftSize: NSSize?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button {
                    model.showSettings(false)
                } label: {
                    Label("返回", systemImage: "chevron.left")
                }
                Spacer()
                Picker("设置", selection: $tab) {
                    ForEach(["通用", "窗口", "外观", "隐私", "存储"], id: \.self) { Text($0) }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 332)
                .onChange(of: tab) {
                    model.recording = false
                    confirmDays = nil
                    confirmLimit = nil
                    cleaning = false
                }
                Spacer()
                Keycap("Esc")
            }
            .padding(.horizontal, 22)
            .frame(height: 58)
            Divider()
            ScrollView(showsIndicators: false) {
                VStack(spacing: tab == "通用" ? 13 : 16) {
                    switch tab {
                    case "窗口": layout
                    case "隐私" where cleaning:
                        HistoryCleanupView(model: model) { cleaning = false }
                    case "隐私": privacy
                    case "外观": StyleSettings(model: model)
                    case "存储": storage
                    default: general
                    }
                }
                .labeledContentStyle(DetailStyle())
                .padding(24)
            }
            .id(cleaning ? "清理历史" : tab)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack {
                Text(model.notice.isEmpty ? status : model.notice)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                if tab == "隐私" {
                    if !cleaning {
                        Button("清理历史…") { cleaning = true }
                            .foregroundStyle(.red)
                            .disabled(model.history.entries.isEmpty)
                    }
                } else {
                    if tab == "通用" {
                        Button("使用指南") {
                            model.showSettings(false)
                            model.welcome = true
                        }
                        .buttonStyle(.link)
                    }
                    if let version {
                        Text("ClipLite  \(version)").foregroundStyle(.secondary)
                    }
                    Button("检查更新…") {
                        model.onCheckUpdates?()
                    }
                    .buttonStyle(.link)
                    .help("从 GitHub 检查新版本，安装前会请你确认")
                }
            }
            .padding(.horizontal, 22)
            .font(.system(size: 12))
            .frame(height: 44)
        }
        .onAppear {
            login = SMAppService.mainApp.status
            model.refreshAccess()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            login = SMAppService.mainApp.status
        }
    }

    @ViewBuilder var general: some View {
        LabeledContent("全局呼出快捷键") {
            Button {
                model.recording = !model.recording || model.recordingPlain
                model.recordingPlain = false
            } label: {
                Keycap(model.recording && !model.recordingPlain ? "按下组合键，Esc 取消" : model.shortcut.label)
            }
            Button("恢复默认") { model.setShortcut(Shortcut()) }
                .foregroundStyle(Color.accentColor)
        }
        LabeledContent("全局纯文本粘贴") {
            Button {
                if model.recordingPlain {
                    model.recording = false
                } else {
                    model.recording = true
                    model.recordingPlain = true
                }
            } label: {
                Keycap(model.recordingPlain ? "按下组合键，Esc 取消" : model.plainShortcut?.label ?? "未设置")
            }
            .help("录制快捷键，按下后以纯文本替换当前剪贴板并粘贴")
            if model.plainShortcut != nil {
                if !model.plainActive { Text("快捷键冲突").foregroundStyle(.orange) }
                Button("停用") { model.setPlainShortcut(nil) }
                    .foregroundStyle(Color.accentColor)
            } else {
                Button("启用 ⌘⇧ V") { model.setPlainShortcut(.plain) }
                    .foregroundStyle(Color.accentColor)
            }
        }
        Divider()
        preference(
            "登录时启动", "登录 Mac 后自动在菜单栏运行。",
            Binding(
                get: { login == .enabled || login == .requiresApproval },
                set: updateLogin
            )
        )
        .disabled(updatingLogin)
        if login == .requiresApproval {
            Button("前往系统设置允许登录项") { SMAppService.openSystemSettingsLoginItems() }
                .foregroundStyle(Color.accentColor)
        }
        preference(
            "回车自动粘贴",
            pasteDetail,
            $model.autoPaste,
            requestAccess: PastePermission.current == .perApp || !model.accessibilityGranted
        )
        Divider()
        preference("连续按键选择", "按住呼出组合键的修饰键，重复按主键切换，松开后使用。", $model.cycle)
        Text("⌘K  快捷操作　　⌘J  多选　　⌘⇧J  顺序粘贴　　⌘P  固定窗口")
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
    }

    private var pasteDetail: String {
        let permission = PastePermission.current
        guard permission == .perApp else {
            return model.accessibilityGranted ? "已授权" + permission.pane + "，关闭时回车仅复制。"
                : "请在「" + permission.pane + "」授权，当前回车仅复制。"
        }
        let prefix = model.pasteGrant.rawValue + " · "
        guard let target = model.pasteTarget else { return prefix + "未识别目标应用" }
        let name = target.name.count > 16 ? String(target.name.prefix(15)) + "…" : target.name
        switch model.pasteRoute {
        case .denied: return prefix + name + " 仅复制"
        case .menu: return prefix + name + (model.autoPaste ? " 使用菜单粘贴" : " 已允许")
        case .keyboard: return prefix + name + (model.autoPaste ? " 可发送 ⌘V" : " 已允许")
        }
    }

    func updateLogin(_ enabled: Bool) {
        updatingLogin = true
        Task { @MainActor in
            let service = SMAppService.mainApp
            do {
                if enabled {
                    try service.register()
                } else {
                    try await service.unregister()
                }
            } catch {
                model.flash("登录项更新失败：\(error.localizedDescription)")
            }
            login = service.status
            updatingLogin = false
        }
    }

    @ViewBuilder var layout: some View {
        LabeledContent("外观") {
            Picker("", selection: $model.theme) {
                ForEach(Theme.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 296)
        }
        LabeledContent("呼出位置") {
            Picker("", selection: $model.position) {
                ForEach(Position.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 296)
        }
        Divider()
        HStack {
            Text("窗口大小").fontWeight(.medium)
            Spacer()
            Button {
                model.resetWindowSize()
            } label: {
                HStack(spacing: 6) {
                    Label("恢复默认大小", systemImage: "arrow.counterclockwise")
                    Keycap("⌘ 0")
                }
            }
            .foregroundStyle(Color.accentColor)
            .help("恢复为 \(Int(Layout.width)) × \(Int(Layout.height)) pt，保留呼出位置和其他偏好")
        }
        dimension("宽度", \.width, Layout.widthRange)
        dimension("高度", \.height, Layout.heightRange)
        Text("拖动边缘或四角调整大小，拖动放大镜移动窗口。预览栏额外占宽 \(Int(Layout.preview)) pt。")
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
        Divider()
        preference("固定窗口", "切换应用或复制后保持可见，按 ⌘P 切换。", $model.pinned)
    }

    private func dimension(
        _ name: String, _ axis: WritableKeyPath<NSSize, CGFloat>, _ range: ClosedRange<CGFloat>
    ) -> some View {
        let value = Binding<CGFloat>(
            get: { (draftSize ?? model.windowSize)[keyPath: axis] },
            set: { newValue in
                var size = draftSize ?? model.windowSize
                size[keyPath: axis] = newValue.rounded()
                if draftSize != nil {
                    draftSize = size
                } else {
                    model.setWindowSize(size)
                }
            }
        )
        return HStack(spacing: 14) {
            Text(name)
            // 连续滑轨不绘制密集刻度；拖动时只预览整数值，松手后再调整窗口。
            Slider(value: value, in: range) { editing in
                if editing {
                    draftSize = model.windowSize
                } else if let size = draftSize {
                    draftSize = nil
                    model.setWindowSize(size)
                }
            }
            .accessibilityLabel("窗口" + name)
            Text("\(Int(value.wrappedValue)) pt")
                .monospacedDigit()
                .frame(width: 60, alignment: .trailing)
        }
    }

    @ViewBuilder var privacy: some View {
        preference("暂停记录", "不记录暂停期间复制的内容。", $model.paused)
        preference(
            "忽略常用密码管理器", "按来源跳过密码、钥匙串访问、1Password、Bitwarden、KeePassXC。",
            $model.ignorePasswordManagers
        )
        preference(
            "跳过敏感文本", "识别验证码和带标记的凭据。关闭时仅临时保留，默认遮罩、不写入存档。",
            $model.skipSensitive
        )
        if !model.skipSensitive {
            LabeledContent("敏感文本自动清除") {
                Picker("", selection: $model.sensitiveMinutes) {
                    ForEach([1, 5, 15, 30], id: \.self) { minutes in
                        Text("\(minutes) 分钟后").tag(minutes)
                    }
                }
                .labelsHidden()
                .frame(width: 132)
            }
        }
        Text("仅影响新记录，识别可能有遗漏。清除记录不会修改系统剪贴板。")
            .foregroundStyle(.secondary)
            .font(.caption)
        preference("退出后保留历史", "关闭后清除磁盘历史。可在「存储」中设置加密。", $model.persistent)
            .disabled(model.storageBlocked)
        HStack {
            Text("自动清理")
            Spacer()
            if let days = confirmDays {
                Text("立即清除 \(days) 天前的非收藏？").foregroundStyle(.secondary)
                Button("取消") { confirmDays = nil }
                Button("确认") {
                    model.retention = days
                    confirmDays = nil
                }
                .foregroundStyle(.red)
            } else {
                Text("保留收藏").foregroundStyle(.secondary)
                Picker(
                    "",
                    selection: Binding(
                        get: { model.retention },
                        set: { days in
                            if days == 0 {
                                model.retention = 0
                            } else {
                                confirmDays = days
                            }
                        }
                    )
                ) {
                    ForEach([0, 1, 7, 14, 30, 90], id: \.self) { days in
                        Text(days == 0 ? "不清理" : "保留 \(days) 天").tag(days)
                    }
                }
                .labelsHidden()
                .frame(width: 132)
            }
        }
        Divider()
        HStack {
            Text("忽略应用")
            Text("按前台应用判断，仅影响新记录").font(.caption).foregroundStyle(.secondary)
            Spacer()
            Button(action: chooseApp) { Label("添加应用", systemImage: "plus") }
                .foregroundStyle(Color.accentColor)
        }
        LazyVStack(spacing: 8) {
            ForEach(model.ignored.keys.sorted(), id: \.self) { id in
                HStack {
                    Text(model.ignored[id] ?? id)
                    Text(id).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        model.ignored.removeValue(forKey: id)
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                }
            }
            if model.ignored.isEmpty {
                Text("尚未添加应用").foregroundStyle(.tertiary).padding(14)
            }
        }
    }

    func chooseApp() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.applicationBundle]
        picker.directoryURL = URL(fileURLWithPath: "/Applications")
        picker.prompt = "忽略此应用"
        model.selectingApplication = true
        defer {
            model.selectingApplication = false
            NSApp.windows.first { $0 is ClipboardPanel }?.makeKeyAndOrderFront(nil)
        }
        guard picker.runModal() == .OK, let url = picker.url else { return }
        guard let id = Bundle(url: url)?.bundleIdentifier else {
            model.flash("未找到应用标识符")
            return
        }
        model.ignored[id] = url.deletingPathExtension().lastPathComponent
    }

    @ViewBuilder var storage: some View {
        StorageUsage(model: model)
        Divider()
        LabeledContent("历史记录上限") {
            if let limit = confirmLimit {
                Text("将移除超出部分，含收藏").foregroundStyle(.secondary)
                Button("取消") { confirmLimit = nil }
                Button("确认") {
                    model.historyLimit = limit
                    confirmLimit = nil
                }.foregroundStyle(.red)
            } else {
                Picker(
                    "",
                    selection: Binding(
                        get: { model.historyLimit },
                        set: { value in
                            if value < model.history.entries.count {
                                confirmLimit = value
                            } else {
                                model.historyLimit = value
                            }
                        }
                    )
                ) {
                    ForEach(History.limits, id: \.self) { value in
                        Text("\(value) 条").tag(value)
                    }
                }.labelsHidden().frame(width: 130)
            }
        }
        preference("加密本地历史", "持久化时使用本机钥匙串。密钥丢失将无法恢复历史。", $model.encryptHistory)
            .disabled(model.storageBlocked)
        Divider()
        LabeledContent("常用片段 · \(model.snippets.count) 条") {
            Button("导入 JSON") { model.exchangeSnippets(importing: true) }
            Button("导出 JSON") { model.exchangeSnippets(importing: false) }
                .disabled(model.snippets.isEmpty)
        }
        Text("手动保存的片段和导出文件不加密，独立于剪贴板历史。请勿保存密码和令牌。")
            .foregroundStyle(.secondary).font(.caption)
        if !model.archiveWarning.isEmpty {
            Text(model.archiveWarning).foregroundStyle(.orange)
        }
    }

    var status: String {
        if !model.archiveWarning.isEmpty { return model.archiveWarning }
        if !model.shortcutActive { return "快捷键不可用，请点击快捷键重新录制" }
        return "共 \(model.history.entries.count) 条 · 上限 \(model.historyLimit) 条或 \(model.history.capacityMiB) MiB"
    }

    func preference(
        _ title: String, _ detail: String, _ value: Binding<Bool>, requestAccess: Bool = false
    ) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                Text(detail).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer()
            if requestAccess {
                Button(model.pasteGrant == .none ? "前往授权…" : "管理授权…") { model.onRequestAccess?() }
                    .buttonStyle(.link)
                    .help("打开「" + PastePermission.current.pane + "」并显示授权步骤")
            }
            Toggle(title, isOn: value).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
    }
}
