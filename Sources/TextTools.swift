import Foundation

enum Transformation: String, CaseIterable {
    case pretty = "JSON 格式化"
    case minify = "JSON 校验并压缩"
    case sql = "SQL 基础排版"
    case xml = "XML 格式化"
    case encode64 = "Base64 编码"
    case decode64 = "Base64 解码"
    case urlEncode = "URL 编码"
    case urlDecode = "URL 解码"
    case unicode = "Unicode 转义"
    case unescape = "Unicode 还原"
    case jwt = "JWT 查看载荷（未验签）"
    case upper = "转为大写"
    case lower = "转为小写"
    case snake = "转为下划线命名"
    case camel = "转为小驼峰命名"
    case trim = "移除行首尾空白"
    case compact = "删除空行"
    case unique = "去除重复行"
    case diff = "对比两条文本"

    func apply(_ text: String, other: String? = nil) -> String? {
        guard text.utf8.count <= 262144 else { return nil }
        switch self {
        case .pretty, .minify:
            guard case .json(let value) = Insight.detect(.plain(text)) else { return nil }
            if self == .pretty { return value }
            // 跳过引号中的空白和转义字符，保留原始数字精度。
            var quoted = false
            var escaped = false
            var output = ""
            for char in value {
                if !quoted && char.isWhitespace { continue }
                if !escaped && char == "\"" { quoted.toggle() }
                escaped = !escaped && char == "\\"
                output.append(char)
            }
            return output
        case .sql: return Self.formatSQL(text)
        case .xml:
            // 只处理本地纯 XML，拒绝 DTD 和外部实体。
            guard !text.contains("<!DOCTYPE"), !text.contains("<!ENTITY"),
                let doc = try? XMLDocument(xmlString: text, options: [.nodeLoadExternalEntitiesNever])
            else {
                return nil
            }
            return doc.xmlString(options: [.nodePrettyPrint])
        case .encode64: return Data(text.utf8).base64EncodedString()
        case .decode64:
            guard let bytes = Data(base64Encoded: text.filter { !$0.isWhitespace }) else { return nil }
            return String(data: bytes, encoding: .utf8)
        case .urlEncode:
            let safe = CharacterSet(
                charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
            return text.addingPercentEncoding(withAllowedCharacters: safe)
        case .urlDecode: return text.removingPercentEncoding
        case .unicode:
            return text.utf16.map { String(format: "\\u%04X", $0) }.joined()
        case .unescape:
            let quoted = "\"" + text.replacingOccurrences(of: "\"", with: "\\\"") + "\""
            return try? JSONDecoder().decode(String.self, from: Data(quoted.utf8))
        case .jwt:
            let segments = text.split(separator: ".", omittingEmptySubsequences: false)
            guard segments.count == 3 else { return nil }
            var base = segments[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            base += String(repeating: "=", count: (4 - base.count % 4) % 4)
            guard let data = Data(base64Encoded: base), let json = String(data: data, encoding: .utf8) else {
                return nil
            }
            return Self.pretty.apply(json)
        case .upper: return text.uppercased()
        case .lower: return text.lowercased()
        case .snake, .camel:
            let words = text.replacingOccurrences(
                of: "([a-z0-9])([A-Z])", with: "$1 $2", options: .regularExpression
            ).lowercased().split { !$0.isLetter && !$0.isNumber }
            if self == .snake { return words.joined(separator: "_") }
            guard let first = words.first else { return nil }
            return String(first) + words.dropFirst().map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
        case .trim, .compact, .unique:
            let lines = text.components(separatedBy: "\n")
            if self == .trim {
                return lines.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "\n")
            }
            var seen = Set<String>()
            return lines.filter { line in
                self == .unique ? seen.insert(line).inserted : !line.allSatisfy(\.isWhitespace)
            }.joined(separator: "\n")
        case .diff:
            guard let other, other.utf8.count <= 262144 else { return nil }
            let a = text.components(separatedBy: "\n")
            let b = other.components(separatedBy: "\n")
            guard max(a.count, b.count) <= 1500 else { return nil }
            let changes = b.difference(from: a)
            if changes.isEmpty { return "两条文本相同" }
            return changes.map { change in
                switch change {
                case .insert(let index, let line, _): return "+ \(index + 1)  \(line)"
                case .remove(let index, let line, _): return "− \(index + 1)  \(line)"
                }
            }.joined(separator: "\n")
        }
    }

    static func formatSQL(_ text: String) -> String? {
        // 仅对常见子句换行，跳过字符串、带引号的标识符及注释，不执行 SQL。
        let pattern =
            #"(?is)'(?:''|[^'])*'|"(?:""|[^"])*"|`[^`]*`|--[^\n]*|/\*.*?\*/|\b(?:SELECT|FROM|WHERE|GROUP\s+BY|ORDER\s+BY|HAVING|LIMIT|OFFSET|(?:LEFT\s+|RIGHT\s+|INNER\s+)?JOIN|UNION(?:\s+ALL)?|VALUES|SET|UPDATE|INSERT\s+INTO|DELETE\s+FROM)\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let matches = regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
        var output = ""
        var start = text.startIndex
        for match in matches {
            guard let range = Range(match.range, in: text), text[range].first?.isLetter == true else { continue }
            let part = text[start..<range.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            if !part.isEmpty { output += part }
            if !output.isEmpty { output += "\n" }
            output += text[range].uppercased() + "\n    "
            start = range.upperBound
        }
        guard !output.isEmpty else { return nil }
        output += text[start...].trimmingCharacters(in: .whitespacesAndNewlines)
        return output
    }
}
