import AppKit
import SwiftUI

@main
enum Smoke {
    // 截图和示例内容跟随产品版本，不覆盖上次发布的测试记录。
    static let version: String = {
        guard let info = NSDictionary(contentsOfFile: "Support/Info.plist"),
            let version = info["CFBundleShortVersionString"] as? String
        else {
            fatalError("读取 ClipLite 版本失败")
        }
        return version
    }()

    static let output = URL(fileURLWithPath: "build").appending(path: version, directoryHint: .isDirectory)

    static func main() throws {
        _ = NSApplication.shared
        let icon = output.appending(path: "ClipLite.app/Contents/Resources/ClipLite.icns")
        if let image = NSImage(contentsOf: icon) { NSApp.applicationIconImage = image }
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        precondition(PaperIcon.active.isTemplate && PaperIcon.paused.isTemplate)
        precondition(PaperIcon.active.size == PaperIcon.paused.size)
        precondition(PaperIcon.active.tiffRepresentation != PaperIcon.paused.tiffRepresentation)
        // 使用合成图，避免测试和文档截图依赖特定版本的系统壁纸。
        guard let image = MediaTask.qrCode("ClipLite"), let png = MediaTask.encode(image) else {
            fatalError("生成测试图片失败")
        }
        try checkAccessibilityGuide()
        checkPastePermissions()
        try checkWorkflows()
        try checkEfficiency(png)
        try checkStorage(png)
        try checkHistoryRestart()
        try checkCompactHistory()
        try checkWindowSize()
        try checkStability()
        try checkHistory(png)
        checkKeys()
        checkFeatures()
        try checkUpgrade(png)
        checkOCR()
        for theme in [Theme.light, .dark] {
            for expanded in [false, true] {
                try render(png, theme: theme, expanded: expanded)
            }
        }
        try render(png, theme: .light, settings: true)
        try render(png, theme: .dark, empty: true)
        try render(png, theme: .dark, page: .actions)
        try render(png, theme: .light, page: .editor)
        try render(png, theme: .light, page: .snippet)
        try render(png, theme: .light, expanded: true, demo: "json")
        try render(png, theme: .dark, expanded: true, demo: "json")
        try render(png, theme: .light, demo: "snippets")
        checkOwnPasteMenu()
        print("历史、筛选、收藏、剪贴板往返、隐私标记、归档及界面渲染测试通过")
    }

    static func checkKeys() {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let model = PanelModel(defaults: nil)
        let app = AppDelegate(model: model, board: board)
        app.configurePanel()
        model.onResize = { app.resize(animated: false) }
        model.onUse = { app.use($0, paste: $1) }
        defer {
            model.onResize = nil
            model.onUse = nil
        }

        // 事件直接交给面板处理，不往用户的前台应用发送按键。
        func key(_ code: UInt16, _ text: String, flags: NSEvent.ModifierFlags = []) -> Bool {
            let event = NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: flags,
                timestamp: 0,
                windowNumber: app.panel.windowNumber,
                context: nil,
                characters: text,
                charactersIgnoringModifiers: text,
                isARepeat: false,
                keyCode: code
            )!
            return app.handlePanelKey(event)
        }

        // 只验证入口和草稿保护，不触发真实的网络检查或安装。
        let menu = NSMenu()
        app.menuNeedsUpdate(menu)
        app.panel.setFrameOrigin(NSPoint(x: -10000, y: -10000))
        let check = menu.item(withTitle: "检查更新…")
        precondition(check?.target === app && check?.action == #selector(AppDelegate.checkForUpdates))
        model.edit("未保存的内容", title: "编辑")
        app.checkForUpdates()
        precondition(model.page == .editor && model.draft == "未保存的内容")
        model.closeTools()
        app.panel.orderOut(nil)

        model.add(Clip(kind: .text, text: "Swift UI"), keepSelection: false)
        model.add(Clip(kind: .text, text: "Swift CLI"), keepSelection: false)
        // 输入法处于组词状态时，候选导航应由系统处理。
        let composing = ComposingEditor(frame: NSRect(x: 0, y: 0, width: 100, height: 30))
        app.panel.contentView?.addSubview(composing)
        precondition(app.panel.makeFirstResponder(composing))
        precondition(!key(123, "") && !key(124, "") && model.category == .all)
        app.panel.makeFirstResponder(nil)
        composing.removeFromSuperview()
        precondition(key(123, "") && model.category == .snippet)
        precondition(key(124, "") && model.category == .all)
        precondition(!key(124, "", flags: .shift))
        precondition(!key(123, "", flags: .option))
        precondition(key(49, " ") && model.expanded)
        precondition(app.panel.frame.width > Layout.width)
        precondition(key(125, "") && model.selected?.text == "Swift UI")
        precondition(key(2, "d", flags: .command) && model.selected?.favorite == true)
        model.query = "Swift"
        let oldRows = model.results.map(\.id)
        let count = board.changeCount
        precondition(model.searching && oldRows.count == 2)
        precondition(key(36, "") && key(18, "1", flags: .command))
        precondition(key(51, "", flags: .command) && key(14, "e", flags: .command))
        precondition(model.page == nil && board.changeCount == count && model.results.map(\.id) == oldRows)
        waitForSearch(model)
        precondition(!key(49, " "))
        precondition(!key(123, "") && !key(124, ""))
        precondition(key(30, "]", flags: .command) && model.category == .text)
        waitForSearch(model)
        precondition(model.query == "Swift" && model.results.count == 2 && model.expanded)
        precondition(key(33, "[", flags: .command) && model.category == .all)
        waitForSearch(model)
        precondition(key(49, " ", flags: .option) && !model.expanded)
        precondition(key(43, ",", flags: .command) && model.settings)
        model.setWindowSize(NSSize(width: 640, height: 502))
        precondition(key(29, "0", flags: .command))
        precondition(model.windowSize == Layout.defaultSize && model.settings)
        precondition(!key(124, "") && model.category == .all)
        model.register = { _ in false }
        model.recording = true
        precondition(key(11, "b", flags: [.control, .option]))
        precondition(model.shortcut.label == "⌥ V")
        model.register = { _ in true }
        model.recording = true
        precondition(key(11, "b", flags: [.control, .option]))
        precondition(model.shortcut.label == "⌃⌥ B")
        precondition(key(53, "") && !model.settings)
        precondition(key(53, "") && model.query.isEmpty)
        precondition(key(19, "2", flags: .command))
        precondition(board.string(forType: .string) == "Swift UI")
        precondition(key(40, "k", flags: .command) && model.page == .actions)
        model.actionQuery = "编辑"
        precondition(key(36, "") && model.page == .editor)
        precondition(!key(123, "") && !key(124, ""))
        model.draft = "new"
        precondition(key(36, "", flags: .command))
        precondition(board.string(forType: .string) == "new" && model.results.count == 2)
        precondition(key(35, "p", flags: .command) && model.pinned)
        precondition(key(38, "j", flags: .command))
        precondition(key(126, ""))
        precondition(key(38, "j", flags: .command))
        precondition(key(36, ""))
        precondition(board.string(forType: .string) == "Swift UI\nSwift CLI")
        precondition(key(14, "e", flags: .command))
        model.draft = "https://example.org/link"
        precondition(key(1, "s", flags: .command))
        precondition(model.results.count == 3 && model.selected?.kind == .link)
        precondition(model.results[1].text == "Swift CLI")
        let beforeDeletion = model.selected?.id
        precondition(key(51, "", flags: .command) && model.deletion != nil)
        precondition(key(6, "z", flags: .command) && model.selected?.id == beforeDeletion)
        model.registerSequence = { _ in true }
        model.accessCheck = { _ in .keyboard }
        model.updateAccess(nil)
        model.mark(model.results[0])
        model.mark(model.results[1])
        precondition(key(38, "J", flags: [.command, .shift]) && model.sequence != nil)
        precondition(key(53, "") && model.sequence == nil)
        model.welcome = true
        precondition(key(36, "") && !model.welcome)
    }

    static func checkHistory(_ png: Data) throws {
        // 只使用一次性命名剪贴板，绝不接触系统通用剪贴板。
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let text = Clip(kind: .text, text: " 中文 Swift UI  \n", source: "编辑器")
        let link = Clip(kind: .link, text: "https://example.com/path")
        let photo = Clip(kind: .image, text: "剪贴板图片.png", data: png, format: NSPasteboard.PasteboardType.png.rawValue)
        for original in [text, link, photo] {
            precondition(original.put(on: board))
            let read = Clip.read(from: board, app: nil)!
            precondition(read.kind == original.kind && read.text == original.text && read.data == original.data)
        }
        let url = URL(fileURLWithPath: "/tmp/测试 文件.txt")
        let file = Clip(kind: .file, text: url.absoluteString)
        precondition(file.put(on: board))
        precondition(Clip.read(from: board, app: nil)?.files.first?.path == url.path)
        for marker in ["ConcealedType", "TransientType", "AutoGeneratedType"] {
            let item = NSPasteboardItem()
            item.setString("skip", forType: .string)
            item.setData(Data(), forType: .init("org.nspasteboard." + marker))
            board.clearContents()
            board.writeObjects([item])
            precondition(Clip.read(from: board, app: nil) == nil)
        }
        let model = PanelModel(defaults: nil)
        model.add(text, keepSelection: false)
        model.favorite(text)
        model.add(link, keepSelection: false)
        model.add(text, keepSelection: false)
        precondition(model.results.count == 2 && model.selected?.favorite == true)
        model.query = "编辑 中文 swift"
        waitForSearch(model)
        precondition(model.results.count == 1)
        model.category = .link
        waitForSearch(model)
        precondition(model.results.isEmpty)
        model.query = ""
        precondition(model.selected?.id == link.id)
        model.category = .favorite
        precondition(model.selected?.id == text.id)
        model.category = .all
        model.move(1)
        precondition(model.selected?.id == link.id)
        model.remove(link)
        precondition(model.selected?.id == text.id)
        let scratch = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let archive = Archive(folder: scratch)
        archive.sync(model.history.entries) { fatalError("归档失败") }
        archive.finish()
        let loaded = try archive.load()
        precondition(loaded.entries.first?.favorite == true)
        archive.sync([]) { fatalError("清理失败") }
        archive.finish()
        precondition(!FileManager.default.fileExists(atPath: scratch.path))
        var history = History(limit: 500)
        for number in 1...510 {
            history.add(Clip(kind: .text, text: String(number)))
        }
        precondition(history.entries.count == 500 && history.entries.last?.text == "11")
    }

    static func render(
        _ png: Data,
        theme: Theme,
        expanded: Bool = false,
        settings: Bool = false,
        empty: Bool = false,
        page: ToolPage? = nil,
        demo: String = ""
    ) throws {
        let model = PanelModel(defaults: nil)
        model.theme = theme
        model.settings = settings
        model.currentPasteTarget = { PasteTarget(bundleID: "test.editor", name: "文本编辑") }
        model.grantCheck = { _ in .partial }
        model.accessCheck = { _ in .denied }
        model.autoPaste = settings
        model.expanded = expanded
        model.shortcutActive = true
        let rows: [(Category, String, String, String, Int)] = [
            (.image, "ClipLite 二维码.png", "访达", "com.apple.finder", 0),
            (.link, "developer.apple.com/swiftui", "Safari", "com.apple.Safari", 2),
            (.text, "明天下午三点，设计评审", "信息", "com.apple.MobileSMS", 8),
            (.text, "let items = clipboard.history", "Xcode", "com.apple.dt.Xcode", 12),
            (.file, "file:///tmp/项目清单.pdf", "访达", "com.apple.finder", 18),
            (.text, "周末徒步路线", "备忘录", "com.apple.Notes", 26),
        ]
        if !empty {
            for (kind, text, source, bundle, age) in rows.reversed() {
                model.add(
                    Clip(
                        kind: kind,
                        text: text,
                        data: kind == .image ? png : nil,
                        source: source,
                        bundle: bundle,
                        date: Date().addingTimeInterval(Double(-age * 60))
                    ), keepSelection: false)
            }
        }
        if page == .actions { model.showActions() }
        if page == .editor { model.edit("明天下午三点，设计评审", title: "编辑内容") }
        if page == .snippet {
            model.beginSnippet()
            model.snippetDraft = Snippet(
                name: "每日进展", group: "工作", tags: "日报  项目",
                body: "{{date}} · 今日进展\n\n已完成：\n待跟进：\n明日计划："
            )
        }
        if demo == "json" {
            model.add(
                .plain(#"{"name":"ClipLite","version":"\#(version)","local":true}"#), keepSelection: false)
        }
        if demo == "snippets" {
            model.commitSnippets([
                Snippet(name: "每日进展", group: "工作", tags: "日报", body: "{{date}}", starred: true),
                Snippet(name: "产品需求评审", group: "工作", tags: "评审", body: "需求概览"),
                Snippet(name: "周会纪要", group: "工作", tags: "会议", body: "{{time}}"),
                Snippet(name: "版本发布说明", group: "开发", tags: "版本", body: "更新内容"),
                Snippet(name: "代码审查清单", group: "开发", tags: "审查", body: "变更影响"),
            ])
            model.category = .snippet
            model.style.accent = "青绿"
        }
        let rect = NSRect(
            x: 0,
            y: 0,
            width: Layout.width + (expanded ? Layout.preview : 0),
            height: Layout.height
        )
        let window = NSPanel(
            contentRect: rect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        let view = PanelHost(rootView: PanelContent(model: model))
        view.sizingOptions = []
        window.appearance = theme.appearance
        window.contentView = view
        window.backgroundColor = .clear
        window.isOpaque = false
        window.setFrameOrigin(NSPoint(x: -10000, y: -10000))
        window.orderFrontRegardless()
        RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let mode =
            page == .actions
            ? "actions"
            : page == .editor ? "editor" : settings ? "settings" : empty ? "empty" : expanded ? "wide" : "compact"
        let suffix = page == .snippet ? "snippet" : demo.isEmpty ? mode : demo
        let filename = "\(theme == .light ? "light" : "dark")-\(suffix).png"
        // 文档截图统一使用 sRGB，不携带测试机器的显示器配置。
        guard let screenshot = bitmap.converting(to: .sRGB, renderingIntent: .default),
            let data = screenshot.representation(using: .png, properties: [:])
        else {
            fatalError("导出界面截图失败")
        }
        try data.write(to: output.appending(path: filename))
        window.orderOut(nil)
    }
}

extension Smoke {
    static func waitForSearch(_ model: PanelModel) {
        let timeout = Date().addingTimeInterval(8)
        while model.searching && Date() < timeout {
            RunLoop.current.run(until: Date().addingTimeInterval(0.005))
        }
        precondition(!model.searching, "搜索超时")
    }

    static func checkFeatures() {
        let model = PanelModel(defaults: nil)
        let text = Clip(kind: .text, text: "剪贴板工具", source: "微信")
        model.add(text, keepSelection: false)
        model.add(.plain("github"), keepSelection: false)
        model.add(.plain("gitub"), keepSelection: false)
        for query in ["jtb", "jiantieban", "wx", "wei xin", "工具 微信"] {
            model.query = query
            waitForSearch(model)
            precondition(model.selected?.id == text.id, "拼音检索失败：\(query)")
        }
        model.query = "wx"
        model.query = "gitub"
        waitForSearch(model)
        precondition(model.results.map(\.text) == ["gitub", "github"])
        model.query = ""
        let old = Date(timeIntervalSinceNow: -10 * 86400)
        let keep = Clip(kind: .text, text: "保留收藏", date: old)
        model.add(keep, keepSelection: false)
        model.favorite(keep)
        model.add(Clip(kind: .text, text: "过期", date: old), keepSelection: false)
        model.retention = 7
        precondition(!model.results.contains { $0.text == "过期" })
        precondition(model.results.contains { $0.id == keep.id })
        model.ignored["org.example.App"] = "示例"
        precondition(model.excluded("org.example.App") && !model.excluded("org.example.App2"))
        let frame = AppDelegate.fittedFrame(
            size: NSSize(width: 820, height: 740),
            center: NSPoint(x: -80, y: 2048),
            screen: NSRect(x: -800, y: 0, width: 800, height: 600)
        )
        precondition(frame == NSRect(x: -792, y: 8, width: 784, height: 584))
        precondition(Insight.detect(.plain("#07F"))?.value == "rgb(0, 119, 255)")
        precondition(Insight.detect(.plain("https://example.org"))?.title == "网页链接")
        precondition(Insight.detect(.plain("javascript:void(0)")) == nil)
        precondition(Insight.detect(.plain("1735689600000"))?.value == Insight.detect(.plain("1735689600"))?.value)
        precondition(Insight.detect(.plain(#"{"a":1}"#))?.title == "JSON")
        precondition(Insight.detect(.plain("[false")) == nil)
        let nested = #"{"z":[1,{},{"s":"a, ] \" b"}],"id":1234567890123456789012345}"#
        let formatted = Insight.detect(.plain(nested))?.value ?? ""
        precondition(formatted.contains("1234567890123456789012345"))
        precondition(formatted.contains(#"a, ] \" b"#))
        precondition((try? JSONSerialization.jsonObject(with: Data(formatted.utf8))) != nil)
        print("操作面板、编辑、多选、拼音、模糊搜索、过期清理、智能识别及布局检查通过")
    }

    static func checkOCR() {
        // 绘制测试文字，仅向本地 Vision 传入合成图像。
        let image = NSImage(size: NSSize(width: 720, height: 150))
        image.lockFocus()
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: 720, height: 150).fill()
        ("剪贴板 ClipLite 123" as NSString).draw(
            at: NSPoint(x: 30, y: 40),
            withAttributes: [.font: NSFont.systemFont(ofSize: 64), .foregroundColor: NSColor.black]
        )
        image.unlockFocus()
        let model = PanelModel(defaults: nil)
        let clip = Clip(kind: .image, text: "test", data: image.tiffRepresentation!)
        model.recognize(clip)
        let deadline = Date().addingTimeInterval(60)
        while model.page == .recognizing && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
        precondition(model.page == .editor && model.draft.contains("123"), "OCR 未识别测试图")
        print("Vision OCR：\(model.draft)")
        model.recognize(clip)
        model.closeTools()
        precondition(model.page == nil && model.recognition == nil)
    }
}
