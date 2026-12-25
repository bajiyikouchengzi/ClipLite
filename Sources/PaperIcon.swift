import AppKit

enum PaperIcon {
    static let active = makeImage(paused: false)
    static let paused = makeImage(paused: true)

    // 按菜单栏的实际尺寸单独勾线，模板图由系统适配深浅色和选中状态。
    private static func makeImage(paused: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            let sheets = NSBezierPath()
            sheets.lineWidth = 1.35
            sheets.lineJoinStyle = .round
            sheets.lineCapStyle = .round

            // 后页只画露出的部分，避免透过透明前页看到交叉线。
            sheets.move(to: NSPoint(x: 4.9, y: 3.5))
            sheets.line(to: NSPoint(x: 2.7, y: 4.1))
            sheets.curve(
                to: NSPoint(x: 1.4, y: 6.5), controlPoint1: NSPoint(x: 1.5, y: 4.4),
                controlPoint2: NSPoint(x: 1, y: 5.2))
            sheets.line(to: NSPoint(x: 3.6, y: 14.1))
            sheets.curve(
                to: NSPoint(x: 6.1, y: 16), controlPoint1: NSPoint(x: 4, y: 15.6),
                controlPoint2: NSPoint(x: 4.8, y: 16.3))
            sheets.move(to: NSPoint(x: 8.4, y: 2.3))
            sheets.curve(
                to: NSPoint(x: 12.8, y: 2.9), controlPoint1: NSPoint(x: 11.3, y: 1.3),
                controlPoint2: NSPoint(x: 12, y: 1))

            // 前页略向右倾，右下角的内弧与外轮廓形成折角。
            sheets.move(to: NSPoint(x: 7.3, y: 2.2))
            sheets.line(to: NSPoint(x: 15, y: 3.1))
            sheets.curve(
                to: NSPoint(x: 16.8, y: 5.4), controlPoint1: NSPoint(x: 16.3, y: 3.2),
                controlPoint2: NSPoint(x: 16.9, y: 4.1))
            sheets.line(to: NSPoint(x: 16.1, y: 12.3))
            sheets.line(to: NSPoint(x: 11.5, y: 16.5))
            sheets.line(to: NSPoint(x: 5.8, y: 15.9))
            sheets.curve(
                to: NSPoint(x: 4.1, y: 13.6), controlPoint1: NSPoint(x: 4.5, y: 15.8),
                controlPoint2: NSPoint(x: 4, y: 14.9))
            sheets.line(to: NSPoint(x: 5, y: 4))
            sheets.curve(
                to: NSPoint(x: 7.3, y: 2.2), controlPoint1: NSPoint(x: 5.1, y: 2.7),
                controlPoint2: NSPoint(x: 6, y: 2))
            sheets.close()
            sheets.move(to: NSPoint(x: 11.5, y: 16.5))
            sheets.curve(
                to: NSPoint(x: 16.1, y: 12.3), controlPoint1: NSPoint(x: 11.7, y: 12.3),
                controlPoint2: NSPoint(x: 12.1, y: 12))
            if paused {
                for x: CGFloat in [9, 12] {
                    sheets.move(to: NSPoint(x: x, y: 6.5))
                    sheets.line(to: NSPoint(x: x, y: 10))
                }
            }
            NSColor.black.setStroke()
            sheets.stroke()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = paused ? "ClipLite，已暂停记录" : "ClipLite"
        return image
    }
}
