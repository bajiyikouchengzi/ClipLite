import AppKit
import SwiftUI

// 独立的非激活面板：切到系统设置后仍可拖动图标，不抢占系统的授权对话框。
final class AccessibilityGuide: NSPanel {
    private let trusted: () -> Bool
    private var timer: Timer?
    private var deadline: Date = .distantPast
    private(set) var granted = false
    var onDismiss: (() -> Void)?

    init(appURL: URL = Bundle.main.bundleURL, trusted: @escaping () -> Bool = AXIsProcessTrusted) {
        self.trusted = trusted
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 272, height: 222),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        title = "ClipLite · 辅助功能"
        level = .floating
        isFloatingPanel = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovableByWindowBackground = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let card = GuideCard(appURL: appURL, icon: NSWorkspace.shared.icon(forFile: appURL.path)) {
            [weak self] in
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
        // 拖放只负责把应用加入列表；以系统实际返回的授权状态为准。
        guard trusted() else { return }
        granted = true
        timer?.invalidate()
        if let host = contentView as? NSHostingView<GuideCard> {
            host.rootView.granted = true
        }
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
    let dismiss: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false
    @State private var manual = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("开启自动粘贴").font(.headline)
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

            AppDragIcon(appURL: appURL, icon: icon)
                .frame(width: 76, height: 76)
                .scaleEffect(hovering && !reduceMotion ? 1.07 : 1)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovering)
                .onHover { hovering = $0 }
                .allowsHitTesting(!granted)
                .padding(.vertical, 6)

            VStack(spacing: 5) {
                if granted {
                    Text("已开启辅助功能")
                    Text("现在可以按回车直接粘贴").foregroundStyle(.secondary)
                } else if manual {
                    Text("点列表下方的「＋」添加 ClipLite")
                    Button("在访达中显示 ClipLite.app") {
                        NSWorkspace.shared.activateFileViewerSelecting([appURL])
                    }
                    .buttonStyle(.link)
                } else {
                    Text("将图标拖到「辅助功能」列表")
                    Text("然后打开 ClipLite 旁的开关").foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 13))
            .frame(height: 42)
            .padding(.bottom, 16)

            Divider()
            HStack(spacing: 7) {
                if granted {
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
            .frame(height: 40)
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
}

private struct AppDragIcon: NSViewRepresentable {
    let appURL: URL
    let icon: NSImage

    func makeNSView(context: Context) -> AppDragView {
        let view = AppDragView()
        view.appURL = appURL
        view.image = icon
        view.imageScaling = .scaleProportionallyUpOrDown
        view.setAccessibilityLabel("将 ClipLite 拖到辅助功能列表")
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
