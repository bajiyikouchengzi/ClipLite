import AppKit

extension AppDelegate {
    func anchorWindow() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        guard let bounds = screen?.visibleFrame else { return }
        let saved = model.defaults?.string(forKey: "panelCenter").map(NSPointFromString)
        switch model.position {
        case .cursor:
            anchor = NSPoint(x: mouse.x, y: mouse.y - model.windowSize.height / 2 + 30)
        case .last:
            if let saved, NSScreen.screens.contains(where: { $0.visibleFrame.contains(saved) }) {
                anchor = saved
                return
            }
            fallthrough
        case .center:
            anchor = NSPoint(x: bounds.midX, y: bounds.midY)
        }
    }

    static func fittedFrame(size: NSSize, center: NSPoint, screen: NSRect) -> NSRect {
        let bounds = screen.insetBy(dx: 8, dy: 8)
        let width = min(size.width, bounds.width)
        let height = min(size.height, bounds.height)
        return NSRect(
            x: min(bounds.maxX - width, max(bounds.minX, (center.x - width / 2).rounded())),
            y: min(bounds.maxY - height, max(bounds.minY, (center.y - height / 2).rounded())),
            width: width,
            height: height
        )
    }

    func resize(animated: Bool) {
        if anchor == nil { anchorWindow() }
        guard let center = anchor else { return }
        let screen = NSScreen.screens.first { $0.frame.contains(center) } ?? panel.screen ?? NSScreen.main
        guard let bounds = screen?.visibleFrame else { return }
        let rect = Self.fittedFrame(
            size: NSSize(width: model.windowSize.width + model.previewWidth, height: model.windowSize.height),
            center: center,
            screen: bounds
        )
        let motion = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.setFrame(rect, display: true, animate: motion)
        panel.invalidateShadow()
    }

    func windowWillStartLiveResize(_ notification: Notification) {
        liveResizeStart = panel.frame.size
    }

    func windowWillResize(_ sender: NSWindow, to proposed: NSSize) -> NSSize {
        let extra = model.previewWidth
        let base = Layout.boundedSize(NSSize(width: proposed.width - extra, height: proposed.height))
        let size = NSSize(width: base.width + extra, height: base.height)
        guard let bounds = sender.screen?.visibleFrame.insetBy(dx: 8, dy: 8) else { return size }
        return NSSize(width: min(size.width, bounds.width), height: min(size.height, bounds.height))
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        guard let start = liveResizeStart else { return }
        liveResizeStart = nil
        finishResize(from: start)
    }

    func finishResize(from start: NSSize) {
        let frame = panel.frame
        guard start != frame.size else { return }

        // 仅在用户松手后写入偏好。预览列不计入基础宽度，未拖动的轴保留原值。
        var size = model.windowSize
        if frame.width != start.width { size.width = frame.width - model.previewWidth }
        if frame.height != start.height { size.height = frame.height }
        model.setWindowSize(size, apply: false)
        didDrag()
    }

    func didDrag() {
        guard let screen = panel.screen else { return }
        let frame = panel.frame
        let fitted = Self.fittedFrame(
            size: frame.size,
            center: NSPoint(x: frame.midX, y: frame.midY),
            screen: screen.visibleFrame
        )
        let center = NSPoint(x: fitted.midX, y: fitted.midY)
        anchor = center
        model.defaults?.set(NSStringFromPoint(center), forKey: "panelCenter")
        panel.setFrame(fitted, display: true)
    }
}
