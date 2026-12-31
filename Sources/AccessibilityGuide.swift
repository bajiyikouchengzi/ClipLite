import AppKit
import SwiftUI

// 独立的非激活面板：切到系统设置后仍可拖动图标，不抢占系统的授权对话框。
final class AccessibilityGuide: NSPanel {
    private let trusted: () -> Bool
    private let grantCheck: (Bool) -> PasteGrant
    private(set) var grant = PasteGrant.none
    private var timer: Timer?
    private var deadline: Date = .distantPast
    private(set) var granted = false
    var onDismiss: (() -> Void)?

    init(
        appURL: URL = Bundle.main.bundleURL, permission: PastePermission = .current,
        target: PasteTarget? = nil,
        grantCheck: @escaping (Bool) -> PasteGrant = { PastePermission.current.grant(targetAllowed: $0) },
        requestAccess: @escaping (PasteRequest) -> Void = { _ = PastePermission.allowed($0, prompt: true) },
        openSettings: @escaping () -> Bool = PastePermission.openSettings,
        trusted: @escaping () -> Bool
    ) {
        self.trusted = trusted
        self.grantCheck = grantCheck
        let size = permission == .perApp ? NSSize(width: 380, height: 460) : NSSize(width: 292, height: 222)
        super.init(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        title = "ClipLite · " + permission.pane
        level = .floating
        isFloatingPanel = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovableByWindowBackground = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let card = GuideCard(
            appURL: appURL, icon: NSWorkspace.shared.icon(forFile: appURL.path),
            permission: permission, target: target, requestAccess: requestAccess, openSettings: openSettings
        ) { [weak self] in
            self?.close()
        }
        let host = NSHostingView(rootView: card)
        host.sizingOptions = []
        contentView = host
    }

    func present(on screen: NSRect, beside settings: NSRect?) {
        let rect = Self.placement(size: frame.size, screen: screen, settings: settings)
        setFrame(rect, display: false)
        orderFrontRegardless()
        deadline = Date().addingTimeInterval(180)
        timer?.invalidate()
        let check = Timer.scheduledTimer(
            timeInterval: 1, target: self, selector: #selector(refresh), userInfo: nil, repeats: true
        )
        check.tolerance = 0.2
        timer = check
        refresh()
    }

    @objc private func refresh() {
        guard isVisible, Date() < deadline else {
            close()
            return
        }
        guard let host = contentView as? NSHostingView<GuideCard> else { return }
        let allowed = trusted()
        if host.rootView.permission == .perApp {
            // 已授权也可管理范围；不因当前 App 可用就关闭引导或显示全部授权。
            let level = grantCheck(allowed)
            guard level != grant || allowed != granted else { return }
            grant = level
            granted = allowed
            var card = host.rootView
            card.grant = level
            card.granted = allowed
            host.rootView = card
            return
        }
        guard allowed else { return }
        granted = true
        timer?.invalidate()
        host.rootView.granted = true
        timer = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: false) { [weak self] _ in
            self?.close()
        }
    }

    override func close() {
        timer?.invalidate()
        timer = nil
        super.close()
        onDismiss?()
        onDismiss = nil
    }

    // 只在打开引导时取一次系统设置窗口的位置，不访问窗口内容或持续跟踪。
    static func settingsFrame() -> NSRect? {
        guard
            let pid = NSRunningApplication.runningApplications(
                withBundleIdentifier: "com.apple.systempreferences"
            ).first?.processIdentifier,
            let top = NSScreen.screens.first?.frame.maxY,
            let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], 0)
                as? [[String: Any]]
        else { return nil }
        for window in list {
            guard window[kCGWindowOwnerPID as String] as? pid_t == pid,
                window[kCGWindowLayer as String] as? Int == 0,
                let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                let rect = CGRect(dictionaryRepresentation: bounds),
                rect.width > 400, rect.height > 300
            else { continue }
            return NSRect(x: rect.minX, y: top - rect.maxY, width: rect.width, height: rect.height)
        }
        return nil
    }

    static func placement(size: NSSize, screen: NSRect, settings: NSRect?) -> NSRect {
        // 优先放在右侧，空间不够则靠左，尽量让出右侧权限列表。
        var x = screen.minX + 16
        if let settings, settings.maxX + size.width + 24 <= screen.maxX {
            x = settings.maxX + 16
        } else if let settings {
            x = max(x, settings.minX - size.width - 16)
        }
        return AppDelegate.fittedFrame(
            size: size, center: NSPoint(x: x + size.width / 2, y: settings?.midY ?? screen.midY),
            screen: screen
        )
    }
}

private struct GuideCard: View {
    let appURL: URL
    let icon: NSImage
    var granted = false
    var grant = PasteGrant.none
    let permission: PastePermission
    let target: PasteTarget?
    let requestAccess: (PasteRequest) -> Void
    let openSettings: () -> Bool
    let dismiss: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false
    @State private var manual = false
    @State private var choice = PasteChoice.selectedApps
    @State private var requested: PasteRequest?
    @State private var settingsUnavailable = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                if permission == .perApp {
                    Image(nsImage: icon).resizable().frame(width: 32, height: 32)
                }
                Text(permission == .perApp ? "自动粘贴授权" : "开启自动粘贴").font(.headline)
                Spacer()
                Button(action: dismiss) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16)).foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭授权引导")
            }
            .padding(.leading, 18)
            .padding(.trailing, 12)
            .padding(.top, 11)

            if permission == .perApp {
                scopePicker
                    .onChange(of: grant, initial: true) { previous, current in
                        if current == .all || previous == .all {
                            choice = current == .all ? .allApps : .selectedApps
                        }
                        requested = nil
                    }
            } else {
                AppDragIcon(appURL: appURL, icon: icon, pane: permission.pane)
                    .frame(width: 76, height: 76)
                    .scaleEffect(hovering && !reduceMotion ? 1.07 : 1)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovering)
                    .onHover { hovering = $0 }
                    .allowsHitTesting(!granted)
                    .padding(.vertical, 6)

                VStack(spacing: 5) {
                    if granted {
                        Text("已开启" + permission.pane)
                        Text("已允许使用自动粘贴").foregroundStyle(.secondary)
                    } else if manual {
                        Text("点列表下方的「＋」添加 ClipLite")
                        Button("在访达中显示 ClipLite.app") {
                            NSWorkspace.shared.activateFileViewerSelecting([appURL])
                        }
                        .buttonStyle(.link)
                    } else {
                        Text("将图标拖到「" + permission.pane + "」列表")
                        Text("然后打开 ClipLite 旁的开关").foregroundStyle(.secondary)
                    }
                }
                .font(.system(size: 13))
                .frame(height: 42)
                .padding(.bottom, 16)
            }
            Spacer(minLength: 0)
            Divider()
            HStack(spacing: 7) {
                if permission == .perApp {
                    Circle().fill(grant == .none ? Color.orange : Color.green).frame(width: 7, height: 7)
                    Text(grant.rawValue)
                    Spacer()
                    requestButton
                } else if granted {
                    Label("授权成功", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    Circle().fill(.orange).frame(width: 6, height: 6)
                    Text("等待授权").foregroundStyle(.secondary)
                    Spacer()
                    Button(manual ? "返回拖拽" : "手动添加") { manual.toggle() }
                        .buttonStyle(.link)
                }
            }
            .font(.system(size: 12))
            .frame(height: permission == .perApp ? 52 : 40)
            .padding(.horizontal, 18)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            Glass()
                .overlay {
                    LinearGradient(
                        colors: scheme == .dark
                            ? [Color.indigo.opacity(0.10), Color.black.opacity(0.16)]
                            : [
                                Color.white.opacity(0.75),
                                Color(red: 0.91, green: 0.95, blue: 1).opacity(0.70),
                            ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                }
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.primary.opacity(0.1))
                .allowsHitTesting(false)
        }
    }

    private var pending: Bool {
        guard let requested else { return false }
        return requested == choice.request(target: target, targetAllowed: granted, grant: grant)
    }

    private var scopePicker: some View {
        VStack(alignment: .leading, spacing: 9) {
            option(.selectedApps, title: "控制指定 App", systemImage: "macwindow",
                   detail: "只控制你选的应用，可在系统设置中添加多个。")
            option(.allApps, title: "控制整台 Mac 和所有 App", systemImage: "desktopcomputer",
                   detail: "可控制所有应用并访问所有数据，请谨慎授权。")
            if let target, choice == .selectedApps {
                Text("当前应用：" + target.name + (granted ? "（已允许）" : "（未允许）"))
                    .lineLimit(1).truncationMode(.middle)
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Divider()
            Text("隐私与安全 → " + permission.pane).fontWeight(.semibold)
            if grant == .all {
                if choice == .allApps {
                    Label("已允许控制整台 Mac 和所有 App。", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else {
                    Text("要缩小范围，请在系统设置中移除 ClipLite，再重新添加并选择「选取 App」。")
                }
                Text("回到目标输入框，呼出 ClipLite，选择记录后按回车测试。")
                    .foregroundStyle(.secondary)
            } else if grant == .partial && choice == .selectedApps && granted {
                Label("当前应用已获授权", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text("点「完成」，回到目标输入框，呼出 ClipLite 后按回车测试。")
                Text("如需添加其他应用，点系统设置中 ClipLite 右侧的「ⓘ」。")
                    .foregroundStyle(.secondary)
            } else {
                if !pending && choice.request(target: target, targetAllowed: granted, grant: grant) != nil {
                    Text("先点下方的授权请求按钮。若没有弹窗，请按以下步骤操作。")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
                instructions
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 18)
        .padding(.top, 10)
    }

    @ViewBuilder private var instructions: some View {
        step(1, pending ? "没弹窗？点应用列表左下角的「＋」" : "点应用列表左下角的「＋」",
             "若已有 ClipLite，可直接点它右侧的「ⓘ」管理。")
        step(2, "在「最近请求」下点「ClipLite」",
             "没有此项？点「选取 App…」→「应用程序」→ ClipLite。")
        if choice == .allApps {
            step(3, "点弹窗左下角的「覆盖系统保护」",
                 "确认信任后，逐项阅读并确认风险，按提示验证身份。")
            if pending {
                Text("左下角状态变为「全部应用授权」才表示授权成功。")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
        } else {
            step(3, "点弹窗右下角的「选取 App」",
                 "勾选要粘贴到的应用，按系统提示确认。")
        }
    }

    private func step(_ number: Int, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Text(String(number))
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.accentColor)
                .frame(width: 20, height: 20)
                .background(Color.accentColor.opacity(0.12), in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(title).fontWeight(.medium)
                Text(detail).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func option(_ value: PasteChoice, title: String, systemImage: String, detail: String) -> some View {
        let selected = choice == value
        return Button { choice = value } label: {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .font(.system(size: 16))
                    .frame(width: 21)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).fontWeight(.medium)
                    Text(detail).font(.system(size: 12)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 59)
            .background(selected ? Color.accentColor.opacity(0.08) : Color.primary.opacity(0.035),
                        in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(
                selected ? Color.accentColor : Color.primary.opacity(0.1)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private var requestButton: some View {
        if let request = choice.request(target: target, targetAllowed: granted, grant: grant) {
            if pending {
                Button(settingsUnavailable ? "请手动打开系统设置" : "返回系统设置") {
                    settingsUnavailable = !openSettings()
                }
                .buttonStyle(.bordered)
            } else {
                Button(choice == .allApps ? "请求全部应用授权" : "请求当前 App 授权") {
                    settingsUnavailable = false
                    requested = request
                    requestAccess(request)
                }
                .buttonStyle(.borderedProminent)
            }
        } else {
            Button("完成", action: dismiss).buttonStyle(.bordered)
        }
    }
}

private struct AppDragIcon: NSViewRepresentable {
    let appURL: URL
    let icon: NSImage
    let pane: String

    func makeNSView(context: Context) -> AppDragView {
        let view = AppDragView()
        view.appURL = appURL
        view.image = icon
        view.imageScaling = .scaleProportionallyUpOrDown
        view.setAccessibilityLabel("将 ClipLite 拖到" + pane + "列表")
        return view
    }

    func updateNSView(_ view: AppDragView, context: Context) {}
}

final class AppDragView: NSImageView, NSDraggingSource {
    var appURL = Bundle.main.bundleURL
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    // 不走 NSImageView 默认的图片拖拽，直接传递当前 .app 的文件 URL。
    override func mouseDown(with event: NSEvent) {}

    func dragItem() -> NSDraggingItem? {
        guard let image, appURL.isFileURL, appURL.pathExtension == "app" else { return nil }
        let item = NSDraggingItem(pasteboardWriter: appURL.absoluteURL as NSURL)
        item.setDraggingFrame(bounds, contents: image)
        return item
    }

    override func mouseDragged(with event: NSEvent) {
        guard let item = dragItem() else { return }
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext)
        -> NSDragOperation
    {
        // 允许系统接收应用引用，但不允许拖拽操作移动或删除应用。
        context == .outsideApplication ? [.copy, .link, .generic] : []
    }
}
