import AppKit
import ImageIO

enum Category: String, Codable, CaseIterable {
    case all = "全部"
    case text = "文本"
    case image = "图片"
    case link = "链接"
    case file = "文件"
    case favorite = "收藏"
    case snippet = "片段"

    var symbol: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .text: return "text.alignleft"
        case .image: return "photo"
        case .link: return "link"
        case .file: return "folder"
        case .favorite: return "star"
        case .snippet: return "text.badge.plus"
        }
    }
}

struct Clip: Identifiable, Codable {
    let id: UUID
    let kind: Category
    let text: String
    let data: Data?
    let format: String?
    let source: String
    let bundle: String?
    let date: Date
    var favorite: Bool
    var revision: UUID?
    var tags: [String]?
    var recognized: String?
    var snippetTitle: String?
    var shortcutSlot: Int?
    var rtf: Data?
    // 只标记新采集的敏感文本，进入归档队列前即剔除。
    var sensitiveUntil: Date?
    var isTemporary: Bool { sensitiveUntil != nil }

    init(
        id: UUID = UUID(),
        kind: Category,
        text: String,
        data: Data? = nil,
        format: String? = nil,
        source: String = "未知应用",
        bundle: String? = nil,
        date: Date = Date()
    ) {
        self.id = id
        self.kind = kind
        self.text = text
        self.data = data
        self.format = format
        self.source = source
        self.bundle = bundle
        self.date = date
        self.favorite = false
    }

    var title: String {
        if isTemporary { return "••••••••  敏感内容" }
        if let snippetTitle { return snippetTitle }
        if kind == .file {
            let names = files.map(\.lastPathComponent)
            return names.joined(separator: "、")
        }
        return text.prefix(160).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    // 正则只编译一次，限制扫描范围，避免在主线程全文匹配大段代码。
    private static let sensitivePattern = try! NSRegularExpression(
        pattern: #"(?i)(?:验证码|动态口令|verification code|one.time code|\bOTP\b).{0,24}\d{4,8}|(?:password|passwd|api[_-]?key|access[_-]?token|密码)\s*[:=：]\s*\S+|bearer\s+\S{8,}|-----BEGIN [A-Z ]*PRIVATE KEY-----"#
    )

    var possiblySensitive: Bool {
        guard kind == .text || kind == .link else { return false }
        let sample = String(text.unicodeScalars.prefix(2048))
        let range = NSRange(sample.startIndex..., in: sample)
        return Self.sensitivePattern.firstMatch(in: sample, range: range) != nil
    }

    var files: [URL] {
        text.split(separator: "\n").compactMap { URL(string: String($0)) }.filter(\.isFileURL)
    }

    var searchBytes: Int { text.utf8.count + (recognized?.utf8.count ?? 0) }

    var size: Int {
        (data?.count ?? 0) + (rtf?.count ?? 0) + searchBytes
    }

    var dimensions: String? {
        guard let data,
            let image = CGImageSourceCreateWithData(data as CFData, nil),
            let props = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any],
            let width = props[kCGImagePropertyPixelWidth] as? Int,
            let height = props[kCGImagePropertyPixelHeight] as? Int
        else {
            return nil
        }
        return "\(width) × \(height)"
    }

    private static let thumbnails: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.totalCostLimit = 4 * 1024 * 1024
        return cache
    }()

    // 大图与列表分开计费，隐藏面板后可以单独释放预览。
    private static let previews: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.totalCostLimit = 6 * 1024 * 1024
        return cache
    }()

    static func clearThumbnails() {
        thumbnails.removeAllObjects()
        clearPreviews()
    }

    static func clearPreviews() {
        previews.removeAllObjects()
    }

    fileprivate func discardImages() {
        guard kind == .image else { return }
        Self.thumbnails.removeObject(forKey: "\(id)-100" as NSString)
        Self.previews.removeObject(forKey: "\(id)-720" as NSString)
        Self.previews.removeObject(forKey: "\(id)-1200" as NSString)
    }

    func thumbnail(pixels: Int) -> NSImage? {
        guard let data else { return nil }
        let key = "\(id)-\(pixels)" as NSString
        let cache = pixels > 100 ? Self.previews : Self.thumbnails
        if let cached = cache.object(forKey: key) {
            return cached
        }
        // 列表只解码缩略图，不把原始大图常驻在显存里。
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else {
            return nil
        }
        let result = NSImage(cgImage: cg, size: .zero)
        cache.setObject(result, forKey: key, cost: cg.bytesPerRow * cg.height)
        return result
    }

    private static func shouldIgnore(_ items: [NSPasteboardItem]) -> Bool {
        // 跳过密码管理器、临时内容和不希望进入剪贴板历史的项目。
        let ignored: Set<String> = [
            "org.nspasteboard.ConcealedType",
            "org.nspasteboard.TransientType",
            "org.nspasteboard.AutoGeneratedType",
            "com.agilebits.onepassword",
        ]
        return items.contains { !ignored.isDisjoint(with: $0.types.map(\.rawValue)) }
    }

    static func plainText(from board: NSPasteboard) -> Clip? {
        // 不为纯文本热键解码图片或转换文件引用，也不把私密剪贴板重写为普通文本。
        let items = board.pasteboardItems ?? []
        guard items.count == 1, !shouldIgnore(items), !items[0].types.contains(.fileURL),
            let text = board.string(forType: .string) ?? board.string(forType: .URL),
            !text.isEmpty, text.utf8.count <= 1024 * 1024
        else { return nil }
        return Clip(kind: .text, text: text)
    }

    static func read(
        from board: NSPasteboard, app: NSRunningApplication?, imageLimit: Int = 16 * 1024 * 1024
    ) -> Clip? {
        let items = board.pasteboardItems ?? []
        guard !shouldIgnore(items) else { return nil }
        let name = app?.localizedName ?? "未知应用"
        let bundle = app?.bundleIdentifier
        let urls = items.compactMap { $0.string(forType: .fileURL) }
        if !urls.isEmpty {
            return Clip(kind: .file, text: urls.joined(separator: "\n"), source: name, bundle: bundle)
        }
        if let type = board.availableType(from: [.png, .tiff]),
            let data = board.data(forType: type)
        {
            guard data.count <= imageLimit else { return nil }
            let clip = Clip(
                kind: .image,
                text: type == .png ? "剪贴板图片.png" : "剪贴板图片.tiff",
                data: data,
                format: type.rawValue,
                source: name,
                bundle: bundle
            )
            return clip.dimensions == nil ? nil : clip
        }
        guard let string = board.string(forType: .string) ?? board.string(forType: .URL),
            string.utf8.count <= 1024 * 1024,
            !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            return nil
        }
        let isLink = string.range(of: #"^https?://\S+$"#, options: [.regularExpression, .caseInsensitive]) != nil
        var clip = Clip(kind: isLink ? .link : .text, text: string, source: name, bundle: bundle)
        if let rich = board.data(forType: .rtf), rich.count <= 1024 * 1024 { clip.rtf = rich }
        return clip
    }

    func put(on board: NSPasteboard) -> Bool {
        switch kind {
        case .file:
            let urls = files
            guard !urls.isEmpty else { return false }
            board.clearContents()
            return board.writeObjects(urls as [NSURL])
        case .image:
            guard let data, let format else { return false }
            board.clearContents()
            return board.setData(data, forType: .init(format))
        default:
            board.clearContents()
            guard board.setString(text, forType: .string) else { return false }
            if let rtf { board.setData(rtf, forType: .rtf) }
            return true
        }
    }
}

struct RecentDeletion {
    let clip: Clip
    let nextID: UUID?
    let expires: Date
}

struct History {
    static let capacities = [48, 96, 192, 384]
    var capacityMiB: Int
    var byteLimit: Int { capacityMiB * 1024 * 1024 }
    var imageLimit: Int { min(64, capacityMiB / 3) * 1024 * 1024 }
    private(set) var entries: [Clip] = []
    var limit: Int
    private(set) var byteCount = 0
    // 图片和富文本原件不参与检索，不能让一张大截图拖慢所有中文短查询。
    private(set) var searchBytes = 0

    private mutating func account(_ item: Clip, adding: Bool) {
        let sign = adding ? 1 : -1
        byteCount += sign * item.size
        searchBytes += sign * item.searchBytes
    }

    private mutating func recount() {
        byteCount = entries.reduce(0) { $0 + $1.size }
        searchBytes = entries.reduce(0) { $0 + $1.searchBytes }
    }

    init(limit: Int = 500, capacityMiB: Int = 48) {
        self.limit = limit
        self.capacityMiB = Self.capacities.contains(capacityMiB) ? capacityMiB : 48
    }

    mutating func add(_ item: Clip) {
        var newest = item
        if let i = entries.firstIndex(where: {
            $0.kind == item.kind && $0.text == item.text && $0.data == item.data
        }) {
            let previous = entries.remove(at: i)
            previous.discardImages()
            account(previous, adding: false)
            newest.favorite = !newest.isTemporary && (previous.favorite || newest.favorite)
            newest.tags = newest.tags ?? previous.tags
            newest.recognized = newest.recognized ?? previous.recognized
        }
        entries.insert(newest, at: 0)
        account(newest, adding: true)
        trim(keepingNewest: newest.size <= byteLimit)
    }

    mutating func trim(keepingNewest: Bool = false) {
        // 同时限制条数和原始数据量，避免连续复制截图导致内存无限增长。
        // 维护增量计数，避免每次复制都重新遍历全部历史。
        while entries.count > max(0, limit) || byteCount > byteLimit {
            // 超字节预算时先换出旧图片，避免一张截图挤掉数百条小文本。单纯超条数仍按时间淘汰。
            let oldImage = byteCount > byteLimit
                ? entries.dropFirst(keepingNewest ? 1 : 0).lastIndex(where: { $0.kind == .image && !$0.favorite })
                : nil
            let index = oldImage ?? entries.lastIndex(where: { !$0.favorite }) ?? (entries.count - 1)
            discard(at: index)
        }
    }

    mutating func remove(_ id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        discard(at: index)
    }

    private mutating func discard(at index: Int) {
        let removed = entries.remove(at: index)
        removed.discardImages()
        account(removed, adding: false)
    }

    mutating func remove(ids: Set<UUID>, includeFavorites: Bool) -> Int {
        let count = entries.count
        entries.removeAll { ids.contains($0.id) && (includeFavorites || !$0.favorite) }
        recount()
        return count - entries.count
    }

    mutating func restore(_ deletion: RecentDeletion) -> Bool {
        let clip = deletion.clip
        // 不挤掉删除后新复制的内容，也不覆盖重新复制的同一条记录。
        guard entries.count < limit, byteCount + clip.size <= byteLimit,
            !entries.contains(where: {
                $0.id == clip.id || ($0.kind == clip.kind && $0.text == clip.text && $0.data == clip.data)
            })
        else { return false }
        let index = entries.firstIndex { $0.id == deletion.nextID } ?? entries.endIndex
        entries.insert(clip, at: index)
        account(clip, adding: true)
        return true
    }

    mutating func toggleFavorite(_ id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].favorite.toggle()
        entries[index].revision = UUID()
    }

    mutating func annotate(_ id: UUID, tags: [String]? = nil, recognized: String? = nil) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        account(entries[index], adding: false)
        if let tags { entries[index].tags = tags }
        if let recognized { entries[index].recognized = recognized }
        account(entries[index], adding: true)
        entries[index].revision = UUID()
        trim()
    }

    mutating func expire(before cutoff: Date) -> Bool {
        let count = entries.count
        entries.removeAll { !$0.favorite && $0.date < cutoff }
        guard entries.count != count else { return false }
        recount()
        return true
    }

    func filtered(_ category: Category) -> [Clip] {
        if category == .all { return entries }
        return entries.filter { category == .favorite ? $0.favorite : $0.kind == category }
    }
}
