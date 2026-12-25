import AppKit
import Vision

enum Insight {
    case json(String)
    case timestamp(String)
    case color(Int)
    case link(URL)

    var title: String {
        switch self {
        case .json: return "JSON"
        case .timestamp: return "Unix 时间戳"
        case .color: return "颜色"
        case .link: return "网页链接"
        }
    }

    var action: String {
        switch self {
        case .json: return "复制格式化 JSON"
        case .timestamp: return "复制本地时间"
        case .color: return "复制 RGB 值"
        case .link: return "在浏览器中打开"
        }
    }

    var value: String {
        switch self {
        case .json(let string), .timestamp(let string): return string
        case .color(let rgb): return "rgb(\(rgb >> 16), \(rgb >> 8 & 255), \(rgb & 255))"
        case .link(let url): return url.absoluteString
        }
    }

    private static func formatJSON(_ input: String) -> String? {
        var result: [UInt8] = []
        var quoted = false
        var escaped = false
        var depth = 0
        var previous: UInt8?
        func newline() {
            result.append(10)
            result.append(contentsOf: repeatElement(32, count: depth * 2))
        }
        for byte in input.utf8 {
            guard result.count < 512 * 1024 else { return nil }
            if quoted {
                result.append(byte)
                if !escaped && byte == 34 { quoted = false }
                escaped = !escaped && byte == 92
                continue
            }
            guard ![9, 10, 13, 32].contains(byte) else { continue }
            let closes = byte == 93 || byte == 125
            let justOpened = previous == 91 || previous == 123
            if closes {
                depth -= 1
                guard depth >= 0 else { return nil }
                if !justOpened { newline() }
            } else if justOpened || previous == 44 {
                newline()
            }
            result.append(byte)
            switch byte {
            case 34: quoted = true
            case 58: result.append(32)
            case 91, 123: depth += 1
            default: break
            }
            previous = byte
        }
        return String(decoding: result, as: UTF8.self)
    }

    static func detect(_ clip: Clip) -> Insight? {
        guard clip.editable, clip.text.utf8.count <= 65536 else { return nil }
        let text = clip.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.first == "{" || text.first == "[" {
            // 先校验语法，再只修改空白，避免格式化时重排键或舍入长数字。
            guard (try? JSONSerialization.jsonObject(with: Data(text.utf8))) != nil,
                let formatted = formatJSON(text)
            else { return nil }
            return .json(formatted)
        }
        if text.first == "#", [4, 7].contains(text.count), text.dropFirst().allSatisfy(\.isHexDigit) {
            let digits = text.dropFirst()
            let hex = digits.count == 3 ? digits.map { "\($0)\($0)" }.joined() : String(digits)
            if let value = Int(hex, radix: 16) { return .color(value) }
        }
        if [10, 13].contains(text.utf8.count), text.allSatisfy(\.isNumber), let time = Double(text) {
            let date = Date(timeIntervalSince1970: text.count == 13 ? time / 1000 : time)
            let format = DateFormatter()
            format.locale = Locale(identifier: "en_US_POSIX")
            format.dateFormat = "yyyy-MM-dd HH:mm:ss ZZZZZ"
            return .timestamp(format.string(from: date))
        }
        if let url = URL(string: text, encodingInvalidCharacters: false),
            let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme),
            let host = url.host, !host.isEmpty
        {
            return .link(url)
        }
        return nil
    }
}

extension Clip {
    var editable: Bool { kind == .text || kind == .link || kind == .snippet }

    static func plain(_ text: String) -> Clip {
        let link = text.range(of: #"^https?://\S+$"#, options: [.regularExpression, .caseInsensitive]) != nil
        return Clip(kind: link ? .link : .text, text: text, source: "ClipLite", bundle: Bundle.main.bundleIdentifier)
    }
}

enum TextRecognition {
    // 只在用户主动操作时加载 Vision；压缩超大截图，限制识别峰值内存。
    static func recognize(_ data: Data, request: VNRecognizeTextRequest) throws -> String {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 3072,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else {
            throw CocoaError(.fileReadCorruptFile)
        }
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = true
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: "\n")
    }
}
