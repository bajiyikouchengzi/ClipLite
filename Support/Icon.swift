import AppKit

// 以左上角为原点，在 440 × 440 的画布中分别绘制底板、后页和卷角前页。
private func color(_ hex: Int, alpha: CGFloat = 1) -> NSColor {
    NSColor(
        srgbRed: CGFloat((hex >> 16) & 255) / 255,
        green: CGFloat((hex >> 8) & 255) / 255,
        blue: CGFloat(hex & 255) / 255,
        alpha: alpha
    )
}

private func drawIcon(in context: CGContext, side: Int) {
    let scale = CGFloat(side) * 848 / (1024 * 440)
    let inset = CGFloat(side) * 88 / 1024
    context.translateBy(x: inset, y: CGFloat(side) - inset)
    context.scaleBy(x: scale, y: -scale)

    func paint(
        _ path: NSBezierPath,
        _ colors: [NSColor],
        from start: NSPoint,
        to end: NSPoint
    ) {
        context.saveGState()
        path.addClip()
        NSGradient(colors: colors)?.draw(
            from: start, to: end,
            options: [.drawsBeforeStartingLocation, .drawsAfterEndingLocation]
        )
        context.restoreGState()
    }

    // 阴影使用设备像素，随图标分辨率缩放，避免小尺寸糊成一团。
    func shadow(_ path: NSBezierPath, offset: CGSize, blur: CGFloat, alpha: CGFloat) {
        context.saveGState()
        context.setShadow(
            offset: CGSize(width: offset.width * scale, height: -offset.height * scale),
            blur: blur * scale,
            color: color(0x002C89, alpha: alpha).cgColor
        )
        NSColor.white.setFill()
        path.fill()
        context.restoreGState()
    }

    let tile = NSBezierPath()
    tile.move(to: NSPoint(x: 130, y: 0))
    tile.line(to: NSPoint(x: 310, y: 0))
    tile.curve(
        to: NSPoint(x: 440, y: 130), controlPoint1: NSPoint(x: 397, y: 0),
        controlPoint2: NSPoint(x: 440, y: 43))
    tile.line(to: NSPoint(x: 440, y: 310))
    tile.curve(
        to: NSPoint(x: 310, y: 440), controlPoint1: NSPoint(x: 440, y: 397),
        controlPoint2: NSPoint(x: 397, y: 440))
    tile.line(to: NSPoint(x: 130, y: 440))
    tile.curve(
        to: NSPoint(x: 0, y: 310), controlPoint1: NSPoint(x: 43, y: 440), controlPoint2: NSPoint(x: 0, y: 397)
    )
    tile.line(to: NSPoint(x: 0, y: 130))
    tile.curve(
        to: NSPoint(x: 130, y: 0), controlPoint1: NSPoint(x: 0, y: 43), controlPoint2: NSPoint(x: 43, y: 0))
    tile.close()
    shadow(tile, offset: CGSize(width: 0, height: 15), blur: 32, alpha: 0.23)
    paint(
        tile, [color(0x72DEFF), color(0x45B4FF), color(0x3896FC), color(0x2871FB)],
        from: NSPoint(x: 185, y: 0), to: NSPoint(x: 240, y: 440)
    )
    tile.addClip()
    color(0xFFFFFF, alpha: 0.28).setStroke()
    tile.lineWidth = 3
    tile.stroke()

    let back = NSBezierPath(
        roundedRect: NSRect(x: 0, y: 0, width: 231, height: 278),
        xRadius: 32, yRadius: 32
    )
    var tilt = AffineTransform()
    tilt.translate(x: 43, y: 113)
    tilt.rotate(byDegrees: -15)
    back.transform(using: tilt)
    shadow(back, offset: CGSize(width: 1, height: 9), blur: 22, alpha: 0.34)
    paint(
        back, [color(0xF1FAFF), color(0xC7E3FF), color(0xA6CEFA)],
        from: NSPoint(x: 86, y: 71), to: NSPoint(x: 198, y: 374)
    )
    color(0xFFFFFF, alpha: 0.85).setStroke()
    back.lineWidth = 1.5
    back.stroke()

    // 前页与卷角共用外轮廓，卷角下方只投一次阴影。
    let page = NSBezierPath()
    page.move(to: NSPoint(x: 166, y: 97))
    page.line(to: NSPoint(x: 328, y: 97))
    page.curve(
        to: NSPoint(x: 368, y: 137), controlPoint1: NSPoint(x: 355, y: 97),
        controlPoint2: NSPoint(x: 368, y: 110))
    page.line(to: NSPoint(x: 368, y: 252))
    page.curve(
        to: NSPoint(x: 352, y: 289), controlPoint1: NSPoint(x: 368, y: 266),
        controlPoint2: NSPoint(x: 363, y: 275))
    page.curve(
        to: NSPoint(x: 290, y: 345), controlPoint1: NSPoint(x: 334, y: 312),
        controlPoint2: NSPoint(x: 311, y: 332))
    page.curve(
        to: NSPoint(x: 260, y: 356), controlPoint1: NSPoint(x: 279, y: 353),
        controlPoint2: NSPoint(x: 272, y: 356))
    page.line(to: NSPoint(x: 166, y: 356))
    page.curve(
        to: NSPoint(x: 126, y: 316), controlPoint1: NSPoint(x: 139, y: 356),
        controlPoint2: NSPoint(x: 126, y: 343))
    page.line(to: NSPoint(x: 126, y: 137))
    page.curve(
        to: NSPoint(x: 166, y: 97), controlPoint1: NSPoint(x: 126, y: 110),
        controlPoint2: NSPoint(x: 139, y: 97))
    page.close()
    shadow(page, offset: CGSize(width: -5, height: 16), blur: 30, alpha: 0.39)
    paint(
        page, [color(0xFFFFFF), color(0xF8FAFF), color(0xE1EBFB)],
        from: NSPoint(x: 215, y: 100), to: NSPoint(x: 310, y: 353)
    )

    // 两段相切曲线模拟纸张翻起的弧面；缩小时加宽亮边以保留纸角。
    page.addClip()
    let curl = NSBezierPath()
    curl.move(to: NSPoint(x: 261, y: 357))
    curl.curve(
        to: NSPoint(x: 302, y: 294), controlPoint1: NSPoint(x: 303, y: 357),
        controlPoint2: NSPoint(x: 277, y: 317))
    curl.curve(
        to: NSPoint(x: 369, y: 251), controlPoint1: NSPoint(x: 324, y: 271),
        controlPoint2: NSPoint(x: 369, y: 296))
    curl.line(to: NSPoint(x: 369, y: 357))
    paint(
        curl, [color(0xCDE8FF), color(0x92C9FF), color(0xC7E4FF)],
        from: NSPoint(x: 296, y: 285), to: NSPoint(x: 333, y: 326)
    )
    NSColor.white.setStroke()
    curl.lineWidth = side <= 64 ? 5 : 2.4
    curl.stroke()
}

let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let side = base * scale
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: side,
            pixelsHigh: side,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!
        let context = NSGraphicsContext(bitmapImageRep: bitmap)!
        NSGraphicsContext.current = context
        drawIcon(in: context.cgContext, side: side)
        NSGraphicsContext.current = nil
        let suffix = scale == 2 ? "@2x" : ""
        let file = folder.appending(path: "icon_\(base)x\(base)\(suffix).png")
        try bitmap.representation(using: .png, properties: [:])!.write(to: file)
    }
}
