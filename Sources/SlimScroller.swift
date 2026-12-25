import SwiftUI

// 只处理本面板内的滚动视图，不修改系统滚动条偏好或文件选择器。
final class PanelHost: NSHostingView<PanelContent> {
    override func layout() {
        super.layout()
        installIndicators(in: self)
    }

    private func installIndicators(in view: NSView) {
        if let scroll = view as? NSScrollView {
            if scroll.scrollerStyle != .overlay { scroll.scrollerStyle = .overlay }
            if scroll.hasVerticalScroller { scroll.hasVerticalScroller = false }
            guard !scroll.subviews.contains(where: { $0 is SlimScroller }) else { return }
            scroll.addSubview(SlimScroller(scroll), positioned: .above, relativeTo: nil)
            return
        }
        if view is NSTextField { return }
        for child in view.subviews { installIndicators(in: child) }
    }
}

final class SlimScroller: NSView {
    private weak var scroll: NSScrollView?
    private var tracking: NSTrackingArea?
    private var hover = false
    private var grip: CGFloat?
    private var hideTimer: Timer?
    private var lastOffset: CGFloat = 0
    private(set) var visible = false
    override var isFlipped: Bool { true }

    init(_ scroll: NSScrollView) {
        self.scroll = scroll
        let bounds = scroll.bounds
        super.init(frame: NSRect(x: bounds.width - 11, y: 0, width: 11, height: bounds.height))
        autoresizingMask = [.minXMargin, .height]
        wantsLayer = true
        alphaValue = 0
        lastOffset = scroll.documentVisibleRect.minY
        let clip = scroll.contentView
        clip.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: clip
        )
        if let doc = scroll.documentView {
            doc.postsFrameChangedNotifications = true
            NotificationCenter.default.addObserver(
                self, selector: #selector(resized), name: NSView.frameDidChangeNotification, object: doc
            )
        }
    }

    required init?(coder: NSCoder) { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self, userInfo: nil
        )
        tracking = area
        addTrackingArea(area)
    }

    // 弹性回滚时钳制位置。滑块视觉宽度为 3/5 pt，命中区域保留 11 pt。
    static func thumb(viewport: CGFloat, content: CGFloat, offset: CGFloat, active: Bool) -> NSRect {
        let track = viewport - 10
        guard track > 0, content > viewport + 0.5 else { return .zero }
        let length = min(track, max(24, track * viewport / content))
        let ratio = min(1, max(0, offset / (content - viewport)))
        return NSRect(x: active ? 3 : 4, y: 5 + (track - length) * ratio, width: active ? 5 : 3, height: length)
    }

    var knob: NSRect {
        guard let scroll, let doc = scroll.documentView else { return .zero }
        return Self.thumb(
            viewport: scroll.contentView.bounds.height, content: doc.bounds.height,
            offset: scroll.documentVisibleRect.minY - doc.bounds.minY, active: hover || grip != nil
        )
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = knob
        guard !rect.isEmpty else { return }
        NSColor.labelColor.withAlphaComponent(hover || grip != nil ? 0.45 : 0.25).setFill()
        NSBezierPath(roundedRect: rect, xRadius: rect.width / 2, yRadius: rect.width / 2).fill()
    }

    @objc private func resized() {
        needsDisplay = true
        if knob.isEmpty { hide() }
    }

    @objc private func scrolled() {
        guard let offset = scroll?.documentVisibleRect.minY, offset != lastOffset else { return }
        lastOffset = offset
        reveal()
    }

    private func reveal() {
        guard !knob.isEmpty else { return }
        if !visible {
            visible = true
            layer?.removeAllAnimations()
            alphaValue = 1
        }
        needsDisplay = true
        guard !hover, grip == nil else {
            hideTimer?.invalidate()
            hideTimer = nil
            return
        }
        // 连续滚动时只推迟同一个计时器，避免每帧排入延迟任务。
        if let hideTimer, hideTimer.isValid {
            hideTimer.fireDate = Date().addingTimeInterval(0.8)
        } else {
            hideTimer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: false) { [weak self] _ in
                self?.hide()
            }
        }
    }

    private func hide() {
        guard visible else { return }
        visible = false
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.18
            animator().alphaValue = 0
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard frame.contains(point), !knob.isEmpty else { return nil }
        return self
    }

    override func mouseEntered(with event: NSEvent) {
        hover = true
        reveal()
    }

    override func mouseExited(with event: NSEvent) {
        hover = false
        reveal()
    }

    override func mouseDown(with event: NSEvent) {
        let y = convert(event.locationInWindow, from: nil).y
        let rect = knob
        guard !rect.isEmpty else { return }
        grip = (rect.minY...rect.maxY).contains(y) ? y - rect.minY : rect.height / 2
        reveal()
        mouseDragged(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let scroll, let doc = scroll.documentView, let grip else { return }
        let y = convert(event.locationInWindow, from: nil).y
        let travel = bounds.height - 10 - knob.height
        guard travel > 0 else { return }
        let ratio = max(0, min(1, (y - grip - 5) / travel))
        var origin = scroll.contentView.bounds.origin
        origin.y = doc.bounds.minY + ratio * (doc.bounds.height - scroll.contentView.bounds.height)
        scroll.contentView.scroll(to: origin)
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    override func mouseUp(with event: NSEvent) {
        grip = nil
        reveal()
    }
}
