import AppKit

extension AppDelegate {
    func anchorWindow() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        guard let bounds = screen?.visibleFrame else { return }
        let saved = model.defaults?.string(forKey: "panelCenter").map(NSPointFromString)
        switch model.position {
        case .cursor:
            anchor = NSPoint(x: mouse.x, y: mouse.y - model.height / 2 + 30)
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
        let width = model.settings ? Layout.width : model.width + (model.expanded ? Layout.preview : 0)
        let height = model.settings ? Layout.height : model.height
        let rect = Self.fittedFrame(
            size: NSSize(width: width, height: height),
            center: center,
            screen: bounds
        )
        let motion = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.setFrame(rect, display: true, animate: motion)
        panel.invalidateShadow()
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
