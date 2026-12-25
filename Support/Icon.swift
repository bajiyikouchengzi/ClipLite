import AppKit

// 构建时生成双层纸张图标，与菜单栏的 square.on.square 对应。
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
        context.cgContext.scaleBy(x: CGFloat(side) / 1024, y: CGFloat(side) / 1024)
        let tile = NSBezierPath(
            roundedRect: NSRect(x: 88, y: 88, width: 848, height: 848),
            xRadius: 198,
            yRadius: 198
        )
        let gradient = NSGradient(
            starting: NSColor(srgbRed: 0.28, green: 0.79, blue: 1, alpha: 1),
            ending: NSColor(srgbRed: 0.23, green: 0.23, blue: 0.88, alpha: 1)
        )
        gradient?.draw(in: tile, angle: -65)
        NSColor.white.withAlphaComponent(0.65).setFill()
        NSBezierPath(
            roundedRect: NSRect(x: 254, y: 362, width: 396, height: 416),
            xRadius: 86,
            yRadius: 86
        ).fill()
        let front = NSBezierPath(
            roundedRect: NSRect(x: 374, y: 246, width: 396, height: 416),
            xRadius: 86,
            yRadius: 86
        )
        NSColor(srgbRed: 0.24, green: 0.47, blue: 0.97, alpha: 1).setStroke()
        front.lineWidth = 46
        front.stroke()
        NSColor.white.setFill()
        front.fill()
        NSGraphicsContext.current = nil
        let suffix = scale == 2 ? "@2x" : ""
        let file = folder.appending(path: "icon_\(base)x\(base)\(suffix).png")
        try bitmap.representation(using: .png, properties: [:])!.write(to: file)
    }
}
