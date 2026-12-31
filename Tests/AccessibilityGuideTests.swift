import AppKit

extension Smoke {
    static func checkAccessibilityGuide() throws {
        // 使用屏幕外面板、模拟权限和独立拖拽剪贴板，不操作系统隐私设置。
        let app = output.appending(path: "ClipLite.app", directoryHint: .isDirectory)
        var trusted = false
        var checks = 0
        let guide = AccessibilityGuide(appURL: app, permission: .accessibility) {
            checks += 1
            return trusted
        }
        let screen = NSRect(x: -12000, y: -10000, width: 1440, height: 900)
        let settings = NSRect(x: -11650, y: -9900, width: 720, height: 650)
        let size = guide.frame.size
        precondition(size.width > 240 && size.height > 200, "引导卡片尺寸异常：\(size)")
        let right = AccessibilityGuide.placement(size: size, screen: screen, settings: settings)
        let left = AccessibilityGuide.placement(
            size: size, screen: screen, settings: settings.offsetBy(dx: 220, dy: 0)
        )
        precondition(screen.contains(right) && right.minX > settings.maxX)
        precondition(screen.contains(left) && left.maxX < settings.minX + 220)
        precondition(screen.contains(AccessibilityGuide.placement(size: size, screen: screen, settings: nil)))

        func findIcon(in view: NSView) -> AppDragView? {
            if let icon = view as? AppDragView { return icon }
            return view.subviews.lazy.compactMap { findIcon(in: $0) }.first
        }

        func snapshot(_ name: String, panel: AccessibilityGuide? = nil) throws {
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
            let view = (panel ?? guide).contentView!
            let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: rep)
            let bitmap = rep.converting(to: .sRGB, renderingIntent: .default)!
            try bitmap.representation(using: .png, properties: [:])!.write(to: output.appending(path: name))
        }

        var dismissed = false
        guide.onDismiss = { dismissed = true }
        guide.appearance = .init(named: .aqua)
        guide.present(on: screen, beside: settings)
        try snapshot("guide-light.png")
        precondition(guide.isVisible && !guide.hidesOnDeactivate && !guide.granted)
        guard let icon = findIcon(in: guide.contentView!), let item = icon.dragItem(),
            let writer = item.item as? NSPasteboardWriting
        else {
            fatalError("没有可拖动的应用图标")
        }
        let center = icon.convert(
            NSPoint(x: icon.bounds.midX, y: icon.bounds.midY), to: guide.contentView?.superview)
        precondition(guide.contentView?.hitTest(center) === icon, "图标无法接收拖拽事件")
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        precondition(board.writeObjects([writer]))
        let dragged = board.string(forType: .fileURL).flatMap { URL(string: $0) }
        precondition(dragged?.isFileURL == true && dragged?.path == app.path)
        precondition(!guide.granted, "拖出应用不代表授权成功")
        guide.appearance = .init(named: .darkAqua)
        try snapshot("guide-dark.png")
        trusted = true
        let timeout = Date().addingTimeInterval(4)
        while !guide.granted && Date() < timeout {
            RunLoop.current.run(until: Date().addingTimeInterval(0.03))
        }
        precondition(guide.granted && guide.isVisible)
        let afterGrant = checks
        try snapshot("guide-success.png")
        while !dismissed && Date() < timeout {
            RunLoop.current.run(until: Date().addingTimeInterval(0.03))
        }
        precondition(dismissed && !guide.isVisible && checks == afterGrant)

        let cancelled = AccessibilityGuide(appURL: app, permission: .accessibility) {
            checks += 1
            return false
        }
        cancelled.present(on: screen, beside: nil)
        cancelled.close()
        let afterClose = checks
        RunLoop.current.run(until: Date().addingTimeInterval(1.3))
        precondition(!cancelled.isVisible && checks == afterClose)
        let target = PasteTarget(bundleID: "test.editor", name: "文本编辑")
        var granted: PasteTarget?
        var allApps = false
        var requests: [PasteRequest] = []
        var settingsOpens = 0
        let scoped = AccessibilityGuide(
            appURL: app, permission: .perApp, target: target,
            grantCheck: { allowed in
                PastePermission.perApp.grant(targetAllowed: allowed, all: { allApps }, any: { granted != nil })
            },
            requestAccess: { requests.append($0) },
            openSettings: { settingsOpens += 1; return true }
        ) { allApps || granted == target }
        scoped.appearance = .init(named: .aqua)
        scoped.present(on: screen, beside: settings)
        defer { scoped.close() }
        precondition(findIcon(in: scoped.contentView!) == nil)
        try snapshot("guide-per-app.png", panel: scoped)
        // 事件仅交给屏幕外的测试窗口，不给系统发键，不打开设置或申请真实权限。
        func click(x: CGFloat, fromTop y: CGFloat) {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = NSEvent.mouseEvent(
                    with: type, location: NSPoint(x: x, y: scoped.frame.height - y), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: scoped.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1
                )!
                scoped.sendEvent(event)
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.18))
        }
        func clickFooter() { click(x: scoped.frame.width - 76, fromTop: scoped.frame.height - 26) }
        click(x: 150, fromTop: 146) // 整台 Mac 和所有 App
        precondition(requests.isEmpty)
        clickFooter()
        precondition(requests == [.allApps] && scoped.grant == .none && !scoped.granted)
        try snapshot("guide-all-pending.png", panel: scoped)
        clickFooter()
        precondition(settingsOpens == 1 && requests == [.allApps])
        click(x: 150, fromTop: 82) // 指定 App
        clickFooter()
        precondition(requests == [.allApps, .app(target)] && scoped.grant == .none)
        try snapshot("guide-selected-pending.png", panel: scoped)
        print("授权按钮：两种范围、无弹窗时返回系统设置、请求不等于授权通过")
        granted = PasteTarget(bundleID: "test.browser", name: "浏览器")
        RunLoop.current.run(until: Date().addingTimeInterval(1.25))
        precondition(!scoped.granted && scoped.isVisible && scoped.grant == .partial)
        granted = target
        let limit = Date().addingTimeInterval(2.5)
        while !scoped.granted && Date() < limit {
            RunLoop.current.run(until: Date().addingTimeInterval(0.03))
        }
        precondition(scoped.granted && scoped.grant == .partial)
        try snapshot("guide-per-app-success.png", panel: scoped)
        allApps = true
        RunLoop.current.run(until: Date().addingTimeInterval(1.4))
        precondition(scoped.isVisible && scoped.grant == .all)
        scoped.appearance = .init(named: .darkAqua)
        try snapshot("guide-all-apps.png", panel: scoped)
        allApps = false
        granted = nil
        RunLoop.current.run(until: Date().addingTimeInterval(1.35))
        precondition(!scoped.granted && scoped.grant == .none)
        print("授权引导：多屏定位、文件 URL、等待授权、成功关闭与取消停止检查通过")
    }
}

private final class PasteReceiver: NSObject {
    var count = 0
    @objc func performTestPaste(_ sender: Any?) { count += 1 }
}

extension Smoke {
    static func checkPastePermissions() {
        for mode in [PastePermission.accessibility, .deviceControl] {
            for allowed in [false, true] {
                let route = mode.route(
                    for: nil, trusted: { allowed },
                    scoped: { _ in fatalError("旧系统不应查询按应用授权") },
                    canPost: { fatalError("旧系统沿用原粘贴路径") }
                )
                precondition(route == (allowed ? .keyboard : .denied))
            }
        }
        if #available(macOS 27.3, *) {
            precondition(PastePermission.current == .perApp && PastePermission.scope != nil)
        }
        let editor = PasteTarget(bundleID: "test.editor", name: "文本编辑")
        let browser = PasteTarget(bundleID: "test.browser", name: "浏览器")
        precondition(PasteChoice.selectedApps.request(target: nil, targetAllowed: false, grant: .none) == nil)
        precondition(PasteChoice.selectedApps.request(target: editor, targetAllowed: false, grant: .partial) == .app(editor))
        precondition(PasteChoice.selectedApps.request(target: editor, targetAllowed: true, grant: .partial) == nil)
        precondition(PasteChoice.allApps.request(target: editor, targetAllowed: true, grant: .partial) == .allApps)
        precondition(PasteChoice.allApps.request(target: nil, targetAllowed: false, grant: .all) == nil)
        let model = PanelModel(defaults: nil)
        model.settings = true
        model.autoPaste = true
        var post = false
        var allowed: PasteTarget? = editor
        var full = false
        model.grantCheck = { current in
            PastePermission.perApp.grant(targetAllowed: current, all: { full }, any: { allowed != nil })
        }
        model.accessCheck = { target in
            PastePermission.perApp.route(
                for: target, trusted: { true }, scoped: { full || $0 == allowed }, canPost: { post }
            )
        }
        model.updateAccess(nil)
        precondition(!model.canPaste)
        model.updateAccess(browser)
        precondition(!model.canPaste && model.pasteGrant == .partial)
        full = true
        model.updateAccess(browser)
        precondition(model.canPaste && model.pasteGrant == .all)
        full = false
        model.updateAccess(editor)
        precondition(model.canPaste && model.pasteRoute == .menu && model.pasteGrant == .partial)
        post = true
        model.updateAccess(editor)
        precondition(model.pasteRoute == .keyboard)
        allowed = nil
        model.updateAccess(editor)
        precondition(!model.canPaste && model.pasteGrant == .none)
        model.settings = false

        // 用模拟权限验证回车和显式复制，不向外部进程投递事件。
        var route: PasteRoute = .menu
        model.currentPasteTarget = { editor }
        model.accessCheck = { _ in route }
        var requests: [Bool] = []
        model.onUse = { _, paste in requests.append(paste) }
        model.add(.plain("授权切换测试"), keepSelection: false)
        model.useSelection()
        model.useSelection(copyOnly: true)
        route = .denied
        model.useSelection()
        route = .keyboard
        model.useSelection()
        model.autoPaste = false
        model.useSelection()
        precondition(requests == [true, false, false, true, false])
        precondition(PasteMenu.matches(title: "粘贴", key: "V", modifiers: 0, enabled: true))
        precondition(!PasteMenu.matches(title: "粘贴", key: "v", modifiers: 1, enabled: true))
        precondition(!PasteMenu.matches(title: "粘贴", key: "v", modifiers: 0, enabled: false))
        precondition(!PasteMenu.matches(title: "执行", key: "v", modifiers: 0, enabled: true))
        print("粘贴授权：新旧系统、按应用隔离、撤权、回车与仅复制通过")
    }

    static func checkOwnPasteMenu() {
        // 仅在本测试进程内构造菜单，回调只计数，既不读取也不写入系统剪贴板。
        let original = NSApp.mainMenu
        defer { NSApp.mainMenu = original }
        let bar = NSMenu(title: "Test")
        bar.addItem(withTitle: "Test", action: nil, keyEquivalent: "").submenu = NSMenu(title: "Test")
        let edit = NSMenu(title: "Edit")
        edit.autoenablesItems = false
        bar.addItem(withTitle: "Edit", action: nil, keyEquivalent: "").submenu = edit
        let receiver = PasteReceiver()
        let paste = edit.addItem(
            withTitle: "Paste", action: #selector(PasteReceiver.performTestPaste(_:)), keyEquivalent: "v"
        )
        paste.target = receiver
        NSApp.mainMenu = bar
        NSApp.setActivationPolicy(.accessory)
        NSApp.finishLaunching()
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        guard let item = PasteMenu.find(pid: getpid()) else { fatalError("找不到测试粘贴菜单") }
        precondition(!PasteMenu.press(item, pid: -1))
        precondition(PasteMenu.press(item, pid: getpid()))
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        precondition(receiver.count == 1)
        print("粘贴菜单：本进程标准菜单定位、进程校验和单次执行通过")
    }
}
