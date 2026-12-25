import Foundation

final class ClipSearch {
    private struct Index {
        let letters: String
        let initials: String
        let tokens: [Substring]

        static func input(_ clip: Clip) -> String {
            let content = clip.kind == .file ? clip.title : clip.text
            return "\(clip.source) \(clip.snippetTitle ?? "") \(content.prefix(1024))".lowercased()
        }

        init(input: String, latin: String?) {
            let words = input.split { !$0.isLetter && !$0.isNumber }
            tokens = words.filter { (3...64).contains($0.utf8.count) && $0.utf8.allSatisfy { $0 < 128 } }
            guard let latin else {
                letters = ""
                initials = ""
                return
            }
            let parts = latin.folding(options: .diacriticInsensitive, locale: nil)
                .lowercased().split { !$0.isLetter && !$0.isNumber }
            letters = parts.joined()
            initials = String(parts.compactMap(\.first))
        }

        func score(_ word: String) -> Int? {
            if letters.contains(word) { return 1 }
            if initials.contains(word) { return 2 }
            guard word.utf8.count >= 4 else { return nil }
            let bytes = Array(word.utf8)
            return tokens.contains { token in
                guard abs(token.utf8.count - bytes.count) <= 1 else { return false }
                return Self.near(bytes, Array(token.utf8))
            } ? 3 : nil
        }

        // 一处增删、替换或相邻字符交换；不分配编辑距离矩阵。
        static func near(_ a: [UInt8], _ b: [UInt8]) -> Bool {
            let i = zip(a, b).prefix { $0 == $1 }.count
            if i == min(a.count, b.count) { return true }
            if a.count > b.count { return a[(i + 1)...] == b[i...] }
            if b.count > a.count { return a[i...] == b[(i + 1)...] }
            if a[(i + 1)...] == b[(i + 1)...] { return true }
            return i + 1 < a.count && a[i] == b[i + 1] && a[i + 1] == b[i]
                && a[(i + 2)...] == b[(i + 2)...]
        }
    }

    private let queue = OperationQueue()
    private weak var current: Operation?
    private var cache: [UUID: Index] = [:]

    init() {
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
    }

    func cancel() {
        current?.cancel()
    }

    func prune(_ ids: Set<UUID>) {
        queue.addOperation { [weak self] in
            guard let self else { return }
            self.cache = self.cache.filter { ids.contains($0.key) }
        }
    }

    func find(
        _ clips: [Clip],
        query: String,
        completion: @escaping ([Clip]) -> Void
    ) {
        let operation = BlockOperation()
        operation.addExecutionBlock { [weak self, weak operation] in
            guard let self, let operation else { return }
            let matches = self.rank(clips, query: query) { operation.isCancelled }
            DispatchQueue.main.async {
                if !operation.isCancelled { completion(matches) }
            }
        }
        current = operation
        queue.addOperation(operation)
    }

    // 以连续汉字为单位复用转写结果，保留多音字上下文；短语表只在本次检索存活。
    private func makeIndex(_ clip: Clip, phrases: inout [String: String]) -> Index {
        let input = Index.input(clip)
        let scalars = input.unicodeScalars
        guard scalars.contains(where: { $0.properties.isIdeographic }) else {
            return Index(input: input, latin: nil)
        }
        // 长文本或密集混排使用整段转换，避免为大量短碎片反复初始化转换器。
        if input.utf8.count > 320 {
            return Index(input: input, latin: input.applyingTransform(.mandarinToLatin, reverse: false))
        }
        var latin = ""
        var cursor = scalars.startIndex
        while cursor < scalars.endIndex {
            guard scalars[cursor].properties.isIdeographic else {
                latin.unicodeScalars.append(scalars[cursor])
                scalars.formIndex(after: &cursor)
                continue
            }
            let start = cursor
            repeat {
                scalars.formIndex(after: &cursor)
            } while cursor < scalars.endIndex && scalars[cursor].properties.isIdeographic
            let phrase = String(scalars[start..<cursor])
            if let cached = phrases[phrase] {
                latin += cached
            } else {
                let converted = phrase.applyingTransform(.mandarinToLatin, reverse: false) ?? phrase
                let separated = " " + converted + " "
                if phrases.count < 1024 { phrases[phrase] = separated }
                latin += separated
            }
        }
        return Index(input: input, latin: latin)
    }

    private func rank(_ clips: [Clip], query: String, cancelled: () -> Bool) -> [Clip] {
        let filter = SearchFilter(query)
        let terms = filter.words.map { word in
            (word, word.utf8.count <= 128 && word.allSatisfy { $0.isASCII && $0.isLetter })
        }
        var phrases: [String: String] = [:]
        var ranked: [(Clip, Int)] = []
        nextClip: for clip in clips {
            if cancelled() { return [] }
            guard filter.accepts(clip) else { continue }
            var total = 0
            for (word, fuzzy) in terms {
                if clip.source.localizedCaseInsensitiveContains(word)
                    || clip.text.localizedCaseInsensitiveContains(word)
                    || clip.snippetTitle?.localizedCaseInsensitiveContains(word) == true
                    || clip.recognized?.localizedCaseInsensitiveContains(word) == true
                    || clip.tags?.contains(where: { $0.localizedCaseInsensitiveContains(word) }) == true
                    || (clip.kind == .file && clip.title.localizedCaseInsensitiveContains(word))
                {
                    continue
                }
                guard fuzzy else { continue nextClip }
                if cache[clip.id] == nil { cache[clip.id] = makeIndex(clip, phrases: &phrases) }
                guard let score = cache[clip.id]?.score(word) else { continue nextClip }
                total += score
            }
            ranked.append((clip, total))
        }
        return ranked.sorted { $0.1 < $1.1 }.map(\.0)
    }
}

struct SearchFilter {
    var words: [String] = []
    private var kinds = Set<Category>()
    private var sources: [String] = []
    private var tags: [String] = []
    private var today = false
    private var starred = false

    init(_ text: String) {
        let aliases: [String: Category] = [
            "img": .image, "url": .link, "file": .file, "text": .text,
        ]
        for part in text.lowercased().split(whereSeparator: \.isWhitespace) {
            let bits = part.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            if bits.count == 2 {
                let prefix = String(bits[0])
                let suffix = String(bits[1])
                switch prefix {
                case "today": today = true
                case "star": starred = true
                case "app":
                    if !suffix.isEmpty { sources.append(suffix) }
                    continue
                case "tag":
                    if !suffix.isEmpty { tags.append(suffix) }
                    continue
                default:
                    guard let kind = aliases[prefix] else {
                        words.append(String(part))
                        continue
                    }
                    kinds.insert(kind)
                }
                if !suffix.isEmpty { words.append(suffix) }
            } else if part.hasPrefix("#"), part.count > 1,
                !([4, 7, 9].contains(part.count) && part.dropFirst().allSatisfy(\.isHexDigit))
            {
                tags.append(String(part.dropFirst()))
            } else {
                words.append(String(part))
            }
        }
    }

    func accepts(_ clip: Clip) -> Bool {
        if !kinds.isEmpty && !kinds.contains(clip.kind) { return false }
        if starred && !clip.favorite { return false }
        if today && !Calendar.current.isDateInToday(clip.date) { return false }
        if !sources.allSatisfy({ clip.source.localizedCaseInsensitiveContains($0) }) { return false }
        return tags.allSatisfy { tag in
            clip.tags?.contains { $0.lowercased() == tag } ?? false
        }
    }
}
