import AppKit
import CoreImage
import UniformTypeIdentifiers
import Vision

enum MediaTask: String {
    case qr = "生成二维码"
    case scan = "识别二维码"
    case shrink = "图片缩放 · 长边 1280"
    case join = "按顺序拼接长图"
    case png = "保存为 PNG"
    case jpeg = "压缩另存为 JPEG"

    static func encode(_ image: CGImage, jpeg: Bool = false) -> Data? {
        let data = NSMutableData()
        let type = jpeg ? UTType.jpeg : .png
        guard let output = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else {
            return nil
        }
        let options = [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary
        CGImageDestinationAddImage(output, image, jpeg ? options : nil)
        return CGImageDestinationFinalize(output) ? data as Data : nil
    }

    static func qrCode(_ text: String) -> CGImage? {
        guard !text.isEmpty, text.utf8.count <= 2000,
            let code = CIFilter(
                name: "CIQRCodeGenerator",
                parameters: [
                    "inputMessage": Data(text.utf8), "inputCorrectionLevel": "M",
                ])?.outputImage
        else { return nil }
        let bounds = code.extent.insetBy(dx: -4, dy: -4)
        let background = CIImage(color: .white).cropped(to: bounds)
        let scale = max(3, floor(800 / bounds.width))
        let output = code.composited(over: background)
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return CIContext(options: [.cacheIntermediates: false]).createCGImage(output, from: output.extent)
    }

    static func image(_ clip: Clip, maxSide: Int) -> CGImage? {
        guard let bytes = clip.data, let source = CGImageSourceCreateWithData(bytes as CFData, nil) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSide,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    static func scanQR(_ image: CGImage) throws -> String? {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        try VNImageRequestHandler(cgImage: image).perform([request])
        return request.results?.compactMap(\.payloadStringValue).first
    }

    static func joinImages(_ items: [Clip]) -> CGImage? {
        guard (2...8).contains(items.count) else { return nil }
        // 限制合成图面积，按需解码并绘制，避免常驻多张原图。
        var sizes: [CGSize] = []
        for item in items {
            guard let image = image(item, maxSide: 1600) else { return nil }
            sizes.append(CGSize(width: image.width, height: image.height))
        }
        let width = sizes.map(\.width).max() ?? 0
        let height = sizes.reduce(0) { $0 + $1.height }
        guard width * height <= 12_000_000,
            let context = CGContext(
                data: nil, width: Int(width), height: Int(height), bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        else { return nil }
        var y = height
        for (clip, size) in zip(items, sizes) {
            guard let image = image(clip, maxSide: 1600) else { return nil }
            y -= size.height
            context.draw(
                image, in: CGRect(x: floor((width - size.width) / 2), y: y, width: size.width, height: size.height))
        }
        return context.makeImage()
    }
}

extension PanelModel {
    func performMedia(_ task: MediaTask, clip: Clip) {
        let items = selectedItems
        let token = UUID()
        mediaToken = token
        draftTitle = task.rawValue
        page = .processing
        visionQueue.async { [weak self] in
            let image: CGImage?
            switch task {
            case .qr: image = MediaTask.qrCode(clip.text)
            case .join: image = MediaTask.joinImages(items)
            case .shrink: image = MediaTask.image(clip, maxSide: 1280)
            case .scan: image = MediaTask.image(clip, maxSide: 3072)
            case .png, .jpeg: image = MediaTask.image(clip, maxSide: 4096)
            }
            var bytes: Data?
            var text: String?
            if let image {
                if task == .scan {
                    text = try? MediaTask.scanQR(image)
                } else {
                    bytes = MediaTask.encode(image, jpeg: task == .jpeg)
                }
            }
            DispatchQueue.main.async { [weak self, bytes, text] in
                guard let self, self.mediaToken == token else { return }
                if let text {
                    self.edit(text, title: "二维码内容")
                } else if let bytes {
                    if task == .png || task == .jpeg {
                        self.closeTools()
                        self.saveImage(bytes, jpeg: task == .jpeg)
                    } else {
                        self.imageOutput = Clip(
                            kind: .image, text: task.rawValue + ".png", data: bytes, format: "public.png")
                        self.page = .image
                    }
                } else {
                    self.closeTools()
                    self.flash(task == .scan ? "没有找到二维码" : "处理失败，请检查图片数量或内容长度")
                }
            }
        }
    }

    func saveImage(_ bytes: Data, jpeg: Bool) {
        let picker = NSSavePanel()
        picker.allowedContentTypes = [jpeg ? .jpeg : .png]
        picker.nameFieldStringValue = jpeg ? "ClipLite.jpg" : "ClipLite.png"
        guard let url = dialog(picker) else { return }
        do {
            try bytes.write(to: url, options: .atomic)
            flash("已保存图片")
        } catch {
            flash("图片保存失败")
        }
    }

    func copyOutput() {
        guard let imageOutput else { return }
        closeTools()
        marked.removeAll()
        onUse?(imageOutput, false)
    }
}
