import CryptoKit
import Foundation

// 大对象由历史、搜索快照和列表共享。事务提交前始终保留原件，提交后只保留读取入口。
final class ClipPayload: Codable {
    static let metadataOnly = CodingUserInfoKey(rawValue: "ClipLite.metadataOnly")!
    private enum CodingKeys: CodingKey { case count, digest, bytes, pairs }

    let count: Int
    let digest: Data
    private let lock = NSLock()
    private var resident: Data?
    private var pairs: Data?
    private var reader: (() throws -> Data)?

    init(_ bytes: Data) {
        count = bytes.count
        digest = Data(SHA256.hash(data: bytes))
        resident = bytes
    }

    required init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        count = try container.decode(Int.self, forKey: .count)
        digest = try container.decode(Data.self, forKey: .digest)
        resident = try container.decodeIfPresent(Data.self, forKey: .bytes)
        if let mask = try container.decodeIfPresent(Data.self, forKey: .pairs), mask.count == 8192 {
            pairs = mask
        }
        guard (0...64 * 1048576).contains(count), digest.count == 32 else {
            throw StoreError.invalidRecord
        }
        if let resident { try validate(resident) }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(count, forKey: .count)
        try container.encode(digest, forKey: .digest)
        try container.encodeIfPresent(lock.withLock { pairs }, forKey: .pairs)
        if encoder.userInfo[Self.metadataOnly] == nil {
            try container.encode(read(), forKey: .bytes)
        }
    }

    // 归档队列仅扫描一次长文本。65536 个可能的相邻字节对各占一位；
    // 位图随元数据一起加密，未持久化、旧归档或缺失位图均回退原文。
    func prepareSearch(from original: Data? = nil) {
        guard let data = lock.withLock({ pairs == nil ? (original ?? resident) : nil }) else { return }
        var mask = [UInt8](repeating: 0, count: 8192)
        data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            guard bytes.count > 1 else { return }
            for i in 1..<bytes.count {
                let pair = Int(bytes[i - 1]) << 8 | Int(bytes[i])
                mask[pair >> 3] |= 1 << (pair & 7)
            }
        }
        lock.withLock { pairs = Data(mask) }
    }

    func mayContain(_ needle: Data) -> Bool {
        guard needle.count > 1, let mask = lock.withLock({ pairs }) else { return true }
        return mask.withUnsafeBytes { (bits: UnsafeRawBufferPointer) in
            var last = Int(needle[needle.startIndex])
            for byte in needle.dropFirst() {
                let pair = last << 8 | Int(byte)
                if bits[pair >> 3] & (1 << (pair & 7)) == 0 { return false }
                last = Int(byte)
            }
            return true
        }
    }

    private func validate(_ bytes: Data) throws {
        guard bytes.count == count, Data(SHA256.hash(data: bytes)) == digest else {
            throw StoreError.invalidRecord
        }
    }

    var isResident: Bool { lock.withLock { resident != nil } }

    func read() throws -> Data {
        let (value, fetch) = lock.withLock { (resident, reader) }
        if let value { return value }
        guard let fetch else { throw StoreError.invalidRecord }
        let bytes = try fetch()
        try validate(bytes)
        return bytes
    }

    func bind(_ fetch: @escaping () throws -> Data) {
        lock.withLock {
            reader = fetch
            resident = nil
        }
    }

    // 关闭持久化前将保留条目切回内存，随后才允许删除数据库。
    func retainInMemory() throws {
        let value = try read()
        lock.withLock {
            resident = value
            reader = nil
        }
    }
}

// 相邻的同来源记录共享应用名与包名，不在全局缓存中延长其生命周期。
final class TextOrigin {
    let source: String
    let bundle: String?

    private init(_ source: String, _ bundle: String?) {
        self.source = source
        self.bundle = bundle
    }

    static func make(_ source: String, _ bundle: String?, reusing last: TextOrigin?) -> TextOrigin {
        if let last, last.source.utf8.elementsEqual(source.utf8), last.bundle == bundle {
            return last
        }
        return TextOrigin(source, bundle)
    }
}

// 普通文本不为图片、OCR、RTF、标签等可选字段预留空间。
// 有附加信息的记录仍按完整 Clip 保存，修改时重新选择表示，保持快照的值语义。
enum HistorySlot {
    case text(UUID, Date, String, TextOrigin)
    indirect case complete(Clip)

    init(_ clip: Clip, reusing last: TextOrigin? = nil) {
        if clip.isSimpleText {
            let origin = TextOrigin.make(clip.source, clip.bundle, reusing: last)
            self = .text(clip.id, clip.date, clip.preview, origin)
        } else {
            self = .complete(clip)
        }
    }

    var origin: TextOrigin? {
        if case .text(_, _, _, let origin) = self { return origin }
        return nil
    }

    var clip: Clip {
        switch self {
        case let .text(id, date, text, origin):
            return Clip(
                id: id, kind: .text, text: text, source: origin.source, bundle: origin.bundle, date: date
            )
        case .complete(let item):
            return item
        }
    }

    var date: Date {
        switch self {
        case .text(_, let date, _, _): return date
        case .complete(let item): return item.date
        }
    }

    func included(in matches: ArchiveMatches) -> Bool {
        switch self {
        case .text(let id, _, _, _):
            return matches.ids.contains(id) || !matches.versions.contains(id, revision: nil)
        case .complete(let item):
            return matches.includes(item)
        }
    }
}

// 物理顺序从旧到新，逻辑下标仍从最新记录开始。队尾淘汰只释放对应槽位。
struct HistoryRows: RandomAccessCollection, MutableCollection {
    private static let empty = HistorySlot(Clip(kind: .text, text: ""))
    private var slots: [HistorySlot]
    private var head = 0
    private var snapshot: (id: UUID, count: Int, extras: IndexSet)?

    init(_ items: [Clip] = []) {
        slots = []
        slots.reserveCapacity(items.count)
        for item in items.reversed() { insert(item, at: 0) }
    }

    init(chronological items: [HistorySlot], snapshotID: UUID?) {
        slots = items
        guard let snapshotID, items.count >= 4096 else { return }
        // 只为刚恢复的有序文本使用时间定位；复杂记录和后续插入仍需逐条核对。
        var extras = IndexSet()
        for i in items.indices where items[i].origin == nil {
            extras.insert(i)
        }
        snapshot = (snapshotID, items.count, extras)
    }

    var startIndex: Int { 0 }
    var endIndex: Int { slots.count - head }

    subscript(index: Int) -> Clip {
        get { slots[slots.count - 1 - index].clip }
        set {
            snapshot = nil
            slots[slots.count - 1 - index] = HistorySlot(newValue)
        }
    }

    func persistable() -> HistoryRows {
        // 绝大多数快照没有临时记录，直接共享只读缓冲区，避免物化百万个 Clip。
        guard slots[head...].contains(where: { slot in
            if case .complete(let clip) = slot { return clip.isTemporary }
            return false
        }) else { return self }
        var copy = self
        copy.removeAll(where: \.isTemporary)
        return copy
    }

    // SQLite REAL 与 Date 共用同一参考时间。时间相同的条目必须全部核对 UUID。
    private func positions(for matches: ArchiveMatches) -> IndexSet {
        guard let snapshot, snapshot.id == matches.snapshotID, matches.ids.count <= 2048 else {
            return IndexSet(integersIn: head..<slots.count)
        }
        var positions = snapshot.extras
        positions.insert(integersIn: snapshot.count..<slots.count)
        for date in matches.dates {
            var lower = 0
            var upper = snapshot.count
            while lower < upper {
                let middle = (lower + upper) / 2
                if slots[middle].date < date {
                    lower = middle + 1
                } else {
                    upper = middle
                }
            }
            let first = lower
            while lower < snapshot.count && slots[lower].date == date { lower += 1 }
            positions.insert(integersIn: first..<lower)
        }
        return positions
    }

    // 先核对候选和已提交版本，再构造完整记录。临时、未落盘和长文本不能漏检。
    func candidates(_ matches: ArchiveMatches, cancelled: () -> Bool) -> [Clip] {
        var result: [Clip] = []
        for (offset, index) in positions(for: matches).reversed().enumerated() {
            if offset.isMultiple(of: 256) && cancelled() { return [] }
            if slots[index].included(in: matches) {
                result.append(slots[index].clip)
            }
        }
        return result
    }

    mutating func insert(_ clip: Clip, at index: Int) {
        let slot = HistorySlot(clip, reusing: slots.last?.origin)
        if index == 0 {
            slots.append(slot)
        } else {
            snapshot = nil
            slots.insert(slot, at: slots.count - index)
        }
    }

    mutating func remove(at index: Int) -> Clip {
        snapshot = nil
        if index != count - 1 { return slots.remove(at: slots.count - 1 - index).clip }
        let clip = slots[head].clip
        slots[head] = Self.empty
        head += 1
        if head >= 256 && head * 2 >= slots.count {
            slots.removeFirst(head)
            head = 0
        }
        return clip
    }

    mutating func removeAll(where predicate: (Clip) -> Bool) {
        let previous = count
        if head > 0 { slots.removeFirst(head) }
        slots.removeAll { predicate($0.clip) }
        if head > 0 || slots.count != previous { snapshot = nil }
        head = 0
    }
}
