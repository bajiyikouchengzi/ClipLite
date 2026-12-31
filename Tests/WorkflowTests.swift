import AppKit
import SwiftUI

extension Smoke {
    static func checkWorkflows() throws {
        checkDeletionAndCleanup()
        checkLinks()
        checkPasteTools()
        try renderWorkflows()
        print("工作流：撤销及超时、清理保护、权限降级、顺序粘贴、纯文本及链接净化通过")
    }

    static func checkDeletionAndCleanup() {
        let model = PanelModel(defaults: nil)
        let first = Clip.plain("第一条")
        var second = Clip.plain("第二条")
        second.tags = ["工作"]
        second.favorite = true
        let recent = Clip.plain("第三条")
        model.add(first, keepSelection: false)
        model.add(second, keepSelection: false)
        model.remove(second)
        precondition(model.deletion?.clip.id == second.id && model.undoKeyAvailable)
        model.add(recent, keepSelection: true)
        model.undoDeletion()
        precondition(model.history.entries.map(\.id) == [recent.id, second.id, first.id])
        precondition(model.selected?.tags == ["工作"] && model.selected?.favorite == true)
        precondition(model.history.byteCount == recent.size + second.size + first.size)

        model.remove(recent)
        model.undoDeletion(now: Date().addingTimeInterval(6))
        precondition(model.history.entries.count == 2 && model.deletion == nil)
        model.remove(first)
        model.query = "第一"
        precondition(!model.undoKeyAvailable)
        model.query = ""
        let replacement = Clip.plain("第一条")
        model.add(replacement, keepSelection: false)
        model.undoDeletion()
        precondition(model.history.entries.first?.id == replacement.id && model.history.entries.count == 2)
        let secret = Clip.plain("验证码：123456")
        model.add(secret, keepSelection: false)
        model.remove(secret)
        precondition(model.deletion == nil)
        model.remove(replacement, allowUndo: false)
        precondition(model.deletion == nil)

        let old = Clip(kind: .file, text: "file:///tmp/sample", date: Date().addingTimeInterval(-40 * 86400))
        let picture = Clip(kind: .image, text: "图", data: Data([1, 2]))
        model.add(old, keepSelection: false)
        model.add(picture, keepSelection: false)
        let images = HistoryFilter(kind: .image, period: .hour).matches(in: model.history)
        precondition(images == [picture.id])
        let targets = HistoryFilter(kind: .file, period: .older).matches(in: model.history)
        precondition(targets == [old.id])
        let range = HistoryFilter(period: .custom, start: old.date, end: old.date)
        precondition(range.matches(in: model.history) == [old.id])
        model.add(first, keepSelection: false)
        model.clear(ids: targets)
        precondition(model.history.entries.map(\.id) == [first.id, picture.id, second.id])
        model.remove(first)
        model.clear()
        precondition(model.deletion == nil && model.history.entries.map(\.id) == [second.id])
        precondition(model.history.byteCount == second.size)
        model.clear(includeFavorites: true)
        precondition(model.history.entries.isEmpty && model.history.byteCount == 0)
    }

    static func checkLinks() {
        let url = "https://example.org/p%20a?id=1&utm_source=share&id=2&key=a%2Bb+c&FBCLID=x#part?x=1"
        let expected = "https://example.org/p%20a?id=1&id=2&key=a%2Bb+c#part?x=1"
        precondition(LinkCleaner.clean(url) == expected)
        precondition(LinkCleaner.clean(expected) == nil)
        precondition(LinkCleaner.clean("https://example.org/?gclid=abc#p") == "https://example.org/#p")
        for protected in ["sig", "Sign", "X-Amz-Signature", "X-Goog-Credential", "to%6ben", "expires"] {
            precondition(LinkCleaner.clean("https://example.org/?utm_id=42&\(protected)=v") == nil)
        }
        precondition(LinkCleaner.clean("https://example.org/#part?utm_source=x") == nil)
        precondition(LinkCleaner.clean("file:///example?gclid=1") == nil)
        let model = PanelModel(defaults: nil)
        model.add(.plain(url), keepSelection: false)
        precondition(model.commands.contains(.cleanLink))
        model.run(.cleanLink)
        precondition(
            model.page == .editor && model.draft == expected && model.history.entries.first?.text == url)
    }

    static func checkPasteTools() {
        // 使用命名剪贴板与模拟发送结果，绝不向前台程序发键或修改全局热键。
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let model = PanelModel(defaults: nil)
        let app = AppDelegate(model: model, board: board)
        model.registerPlain = { _ in true }
        model.setPlainShortcut(.next)
        precondition(model.plainShortcut == nil)
        model.setPlainShortcut(model.shortcut)
        precondition(model.plainShortcut == nil)
        model.setPlainShortcut(.plain)
        precondition(model.plainActive && model.plainShortcut == .plain)
        var text = Clip.plain("示例文本")
        text.rtf = Data(#"{\rtf1 example}"#.utf8)
        precondition(text.put(on: board))
        let plain = Clip.plainText(from: board)!
        precondition(plain.rtf == nil && plain.text == text.text)
        var sends = 0
        app.commitPaste(plain, sequential: false, expectedCount: board.changeCount) { done in
            sends += 1
            done(true)
        }
        precondition(sends == 1 && board.data(forType: .rtf) == nil)
        model.setPlainShortcut(nil)
        precondition(!model.plainActive)
        board.clearContents()
        let privateItem = NSPasteboardItem()
        privateItem.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        privateItem.setString("忽略", forType: .string)
        board.writeObjects([privateItem])
        precondition(Clip.plainText(from: board) == nil)

        let link = Clip.plain("https://example.org")
        model.add(text, keepSelection: false)
        model.add(link, keepSelection: false)
        model.accessCheck = { _ in .denied }
        model.autoPaste = true
        var wantsPaste = true
        model.onUse = { _, paste in wantsPaste = paste }
        model.use(link)
        precondition(!wantsPaste)
        model.mark(text)
        model.mark(link)
        var registered = false
        model.registerSequence = { enabled in
            registered = enabled
            return true
        }
        model.startSequence()
        precondition(!registered && model.marked.count == 2)
        model.accessCheck = { _ in .keyboard }
        model.updateAccess(nil)
        precondition(model.canPaste && model.commands.contains(.startSequence))
        model.run(.startSequence)
        precondition(registered && model.sequence?.current == text.id && model.marked.isEmpty)
        let stale = board.changeCount
        board.clearContents()
        app.commitPaste(text, sequential: true, expectedCount: stale) { _ in fatalError("剪贴板已变化") }
        precondition(model.sequence?.progress == "1/2")
        app.commitPaste(text, sequential: true, expectedCount: board.changeCount) { $0(false) }
        precondition(model.sequence?.progress == "1/2")
        app.commitPaste(text, sequential: true, expectedCount: board.changeCount) { $0(true) }
        precondition(board.string(forType: .string) == text.text && model.sequence?.current == link.id)
        app.commitPaste(link, sequential: true, expectedCount: board.changeCount) { $0(true) }
        precondition(board.string(forType: .string) == link.text && model.sequence == nil && !registered)
        model.mark(text)
        model.mark(link)
        model.startSequence()
        model.paused = true
        precondition(model.sequence == nil && !registered)
        model.paused = false
        model.mark(text)
        model.mark(link)
        model.startSequence()
        model.remove(text)
        precondition(model.sequence == nil && !registered)
    }

    static func renderWorkflows() throws {
        let model = PanelModel(defaults: nil)
        model.shortcutActive = true
        model.welcome = true
        let window = NSPanel(
            contentRect: NSRect(x: -12000, y: -11000, width: Layout.width, height: Layout.height),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        let host = PanelHost(rootView: PanelContent(model: model))
        host.sizingOptions = []
        window.contentView = host
        window.appearance = Theme.light.appearance
        window.backgroundColor = .clear
        window.isOpaque = false
        window.setFrameOrigin(NSPoint(x: -12000, y: -11000))
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        func render(_ filename: String) throws {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            let view = window.contentView!
            let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let rep = bitmap.converting(to: .sRGB, renderingIntent: .default)!
            try rep.representation(using: .png, properties: [:])!.write(to: output.appending(path: filename))
        }
        try render("welcome.png")
        model.finishWelcome()
        precondition(!model.welcome)
        for text in ["林晓", "工作室", "hello@example.org"] {
            model.add(.plain(text), keepSelection: false)
        }
        for item in model.results.reversed() { model.mark(item) }
        try render("sequence.png")
        model.marked.removeAll()
        model.remove(model.results[0])
        try render("undo.png")
        model.undoDeletion()
        model.notice = ""
        let cleanup = NSHostingView(
            rootView: HistoryCleanupView(model: model, dismiss: {})
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .windowBackgroundColor))
        )
        cleanup.sizingOptions = []
        window.contentView = cleanup
        window.backgroundColor = .windowBackgroundColor
        try render("cleanup.png")
        for tab in ["隐私", "存储"] {
            let settings = NSHostingView(
                rootView: SettingsContent(model: model, tab: tab)
                    .buttonStyle(.plain)
                    .background(Color(nsColor: .windowBackgroundColor))
            )
            settings.sizingOptions = []
            window.contentView = settings
            try render(tab == "存储" ? "storage.png" : "privacy.png")
        }
        window.contentView = host
        let row = Clip.plain("林晓\t产品设计\t上海\tlin@example.org")
        model.add(row, keepSelection: false)
        model.annotate(row.id, tags: ["工作"])
        model.showingFilters = true
        model.filters.period = .today
        try render("filters.png")
        model.toggleFilters()
        model.run(.split)
        try render("split.png")
        model.closeTools()
        model.run(.exportFile)
        try render("export-file.png")
        model.closeTools()
        model.add(.plain("验证码：123456"), keepSelection: false)
        model.expanded = true
        window.setContentSize(NSSize(width: Layout.width + Layout.preview, height: Layout.height))
        window.contentView = host
        try render("masked.png")
    }
}

extension Smoke {
    static func checkWindowSize() throws {
        // 只使用隔离的尺寸偏好和命名剪贴板，不读取用户的历史或片段。
        let suite = "ClipLite.WindowTest." + UUID().uuidString
        let preferences = UserDefaults(suiteName: suite)!
        defer { preferences.removePersistentDomain(forName: suite) }
        preferences.set(687.0, forKey: "width")
        precondition(PanelModel.savedWindowSize(from: preferences) == NSSize(width: 687, height: 466))
        preferences.set(1200.0, forKey: "width")
        preferences.set(100.0, forKey: "height")
        precondition(PanelModel.savedWindowSize(from: preferences) == NSSize(width: 1000, height: 390))

        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let model = PanelModel(defaults: nil)
        let app = AppDelegate(model: model, board: board)
        app.configurePanel()
        let window = app.panel!
        precondition(window.styleMask.contains(.resizable))
        model.pinned = true
        model.position = .last
        model.expanded = true
        window.setContentSize(NSSize(width: 916, height: 466))
        app.windowWillStartLiveResize(Notification(name: NSWindow.willStartLiveResizeNotification))
        window.setContentSize(NSSize(width: 1012, height: 530))
        precondition(model.windowSize == Layout.defaultSize)
        app.windowDidEndLiveResize(Notification(name: NSWindow.didEndLiveResizeNotification))
        precondition(model.windowSize == NSSize(width: 686, height: 530))
        precondition(model.previewWidth == 326)

        model.showSettings(true)
        precondition(model.previewWidth == 0)
        let compact = app.windowWillResize(window, to: NSSize(width: 240, height: 250))
        precondition(compact == NSSize(width: 530, height: 390))
        window.setContentSize(compact)
        app.finishResize(from: NSSize(width: 686, height: 530))
        precondition(model.windowSize == compact)
        model.run(.resetSize)
        precondition(model.windowSize == Layout.defaultSize)
        precondition(model.expanded && model.pinned && model.position == .last)
        model.showSettings(false)
        precondition(model.previewWidth == 326 && model.windowSize.width == Layout.width)

        // 检查窗口页本身，确保宽高滑块和恢复按钮能在默认大小下显示。
        let settings = SettingsContent(model: model, tab: "窗口")
        let host = NSHostingView(
            rootView: settings.buttonStyle(.plain).background(Color(nsColor: .windowBackgroundColor))
        )
        host.sizingOptions = []
        window.contentView = host
        window.appearance = Theme.light.appearance
        window.setContentSize(Layout.defaultSize)
        window.setFrameOrigin(NSPoint(x: -12000, y: -11000))
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let rep = bitmap.converting(to: .sRGB, renderingIntent: .default)!
        try rep.representation(using: .png, properties: [:])!.write(to: output.appending(path: "window-size.png"))
        print("窗口：尺寸边界、旧偏好、预览宽度、松手保存及还原通过")
    }
}
