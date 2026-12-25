import AppKit

extension Smoke {
    static func checkAccessibilityGuide() throws {
        // 使用屏幕外面板、模拟权限和独立拖拽剪贴板，不操作系统隐私设置。
        let app = output.appending(path: "ClipLite.app", directoryHint: .isDirectory)
        var trusted = false
        var checks = 0
        let guide = AccessibilityGuide(appURL: app) {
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

        func snapshot(_ name: String) throws {
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
            let view = guide.contentView!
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

        let cancelled = AccessibilityGuide(appURL: app) {
            checks += 1
            return false
        }
        cancelled.present(on: screen, beside: nil)
        cancelled.close()
        let afterClose = checks
        RunLoop.current.run(until: Date().addingTimeInterval(1.3))
        precondition(!cancelled.isVisible && checks == afterClose)
        print("授权引导：多屏定位、文件 URL、等待授权、成功关闭与取消停止检查通过")
    }
}
