import Foundation

final class ClipSearch {
    private struct Index {
        let letters: String
        let initials: String
        let tokens: [Substring]
        let cost: Int
        let revision: UUID?

        static func input(_ clip: Clip) -> String {
            let content = clip.kind == .file ? clip.title : clip.preview
            var input = "\(clip.source) \(clip.snippetTitle ?? "") \(content.prefix(1024))"
            // 仅在需要拼音匹配时转写，限制长截图识别结果与标签的额外开销。
            if let recognized = clip.recognized { input += " " + recognized.prefix(512) }
            if let tags = clip.tags { input += " " + tags.joined(separator: " ").prefix(256) }
            return input.lowercased()
        }

        init(input: String, latin: String?, revision: UUID?) {
            self.revision = revision
            let words = input.split { !$0.isLetter && !$0.isNumber }
            tokens = words.filter { (3...64).contains($0.utf8.count) && $0.utf8.allSatisfy { $0 < 128 } }
            let base = input.utf8.count + tokens.count * MemoryLayout<Substring>.stride
            guard let latin else {
                cost = base
                letters = ""
                initials = ""
                return
            }
            let parts = latin.folding(options: .diacriticInsensitive, locale: nil)
                .lowercased().split { !$0.isLetter && !$0.isNumber }
            letters = parts.joined()
            initials = String(parts.compactMap(\.first))
            cost = base + letters.utf8.count + initials.utf8.count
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
    private var cacheCost = 0
    private let budget = 8 * 1024 * 1024

    // 仅在主线程读取上次已完成检索的提示；索引本身只由串行队列操作。
    private var hasIndex = false

    func delay(for filter: SearchFilter, count: Int, bytes: Int) -> TimeInterval {
        if bytes > 2 * 1024 * 1024 { return 0.045 }
        let phonetic = filter.words.contains { word in
            word.utf8.count <= 128 && word.allSatisfy { $0.isASCII && $0.isLetter }
        }
        if count > 500 { return phonetic && !hasIndex ? 0.035 : 0.018 }
        if phonetic { return hasIndex ? 0.010 : 0.020 }
        return 0.005
    }

    func releaseIndexes() {
        hasIndex = false
        queue.addOperation { [weak self] in
            self?.cache.removeAll()
            self?.cacheCost = 0
        }
    }

    init() {
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
    }

    func cancel() {
        current?.cancel()
    }

    func discard(_ ids: [UUID]) {
        queue.addOperation { [weak self] in
            guard let self else { return }
            for id in ids {
                if let old = self.cache.removeValue(forKey: id) { self.cacheCost -= old.cost }
            }
        }
    }

    func prune(_ ids: Set<UUID>) {
        queue.addOperation { [weak self] in
            guard let self else { return }
            self.cache = self.cache.filter { ids.contains($0.key) }
            self.cacheCost = self.cache.values.reduce(0) { $0 + $1.cost }
        }
    }

    func find<C: Collection>(
        _ clips: C,
        query: String,
        archive: Archive? = nil,
        completion: @escaping ([Clip]) -> Void
    ) where C.Element == Clip {
        let operation = BlockOperation()
        operation.addExecutionBlock { [weak self, weak operation] in
            guard let self, let operation else { return }
            let filter = SearchFilter(query)
            // 纯英文可能是拼音或容错词，不能以 FTS 字面命中作为必要条件。
            let candidates = filter.literal.flatMap { archive?.candidates($0) }
            let matches: [Clip]
            if let candidates, let rows = clips as? HistoryRows, candidates.ids.count < rows.count / 8 {
                let selected = rows.candidates(candidates) { operation.isCancelled }
                matches = self.rank(selected, filter: filter, candidates: nil) { operation.isCancelled }
            } else {
                matches = self.rank(clips, filter: filter, candidates: candidates) { operation.isCancelled }
            }
            let indexed = !self.cache.isEmpty
            DispatchQueue.main.async {
                guard !operation.isCancelled else { return }
                self.hasIndex = indexed
                completion(matches)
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
            return Index(input: input, latin: nil, revision: clip.revision)
        }
        // 长文本或密集混排使用整段转换，避免为大量短碎片反复初始化转换器。
        if input.utf8.count > 320 {
            return Index(
                input: input,
                latin: input.applyingTransform(.mandarinToLatin, reverse: false),
                revision: clip.revision
            )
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
        return Index(input: input, latin: latin, revision: clip.revision)
    }

    private func rank<C: Collection>(
        _ clips: C, filter: SearchFilter, candidates: ArchiveMatches?, cancelled: () -> Bool
    ) -> [Clip] where C.Element == Clip {
        let terms = filter.words.map { word in
            (word, word.utf8.count <= 128 && word.allSatisfy { $0.isASCII && $0.isLetter })
        }
        var phrases: [String: String] = [:]
        var ranked: [(Clip, Int)] = []
        var offset = 0
        nextClip: for clip in clips {
            // 过滤索引候选时逐条访问 Operation 的锁会成为主要开销。
            if offset.isMultiple(of: 128) && cancelled() { return [] }
            offset += 1
            guard candidates?.includes(clip) != false else { continue }
            guard !cancelled(), filter.accepts(clip) else { continue }
            // 临时记录可按类型和来源筛选，不以正文匹配或构建拼音索引。
            if clip.isTemporary {
                let matches = terms.allSatisfy { word, _ in
                    clip.title.contains(word) || clip.source.localizedCaseInsensitiveContains(word)
                }
                guard matches else { continue }
                ranked.append((clip, 0))
                continue
            }
            var total = 0
            var index: Index?
            for (word, fuzzy) in terms {
                if clip.source.localizedCaseInsensitiveContains(word)
                    || clip.containsText(word)
                    || clip.snippetTitle?.localizedCaseInsensitiveContains(word) == true
                    || clip.recognized?.localizedCaseInsensitiveContains(word) == true
                    || clip.tags?.contains(where: { $0.localizedCaseInsensitiveContains(word) }) == true
                    || (clip.kind == .file && clip.title.localizedCaseInsensitiveContains(word))
                {
                    continue
                }
                guard fuzzy else { continue nextClip }
                if index == nil, let cached = cache[clip.id] {
                    // OCR 或标签修改后 ID 不变，必须按修订号淘汰旧索引。
                    if cached.revision == clip.revision {
                        index = cached
                    } else {
                        cacheCost -= cached.cost
                        cache.removeValue(forKey: clip.id)
                    }
                }
                if index == nil {
                    let built = makeIndex(clip, phrases: &phrases)
                    index = built
                    // 达到估算预算后仅在本条查询内复用，不能因此漏掉匹配结果。
                    if cacheCost + built.cost <= budget {
                        cache[clip.id] = built
                        cacheCost += built.cost
                    }
                }
                guard let score = index?.score(word) else { continue nextClip }
                total += score
            }
            ranked.append((clip, total))
        }
        if ranked.contains(where: { $0.1 > 0 }) { ranked.sort { $0.1 < $1.1 } }
        return ranked.map(\.0)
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

    var literal: String? {
        words.first { word in
            word.utf8.count <= 128 && word.unicodeScalars.count >= 3
                && word.unicodeScalars.allSatisfy { $0.properties.isIdeographic || (48...57).contains($0.value) }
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
