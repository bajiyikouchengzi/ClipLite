import CryptoKit
import Foundation
import Security
import SQLite3

enum StoreError: Error {
    case database, unavailableKey, invalidRecord
}

enum HistoryKey {
    static func load(create: Bool) throws -> SymmetricKey {
        let identity: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "local.cliplite.history",
            kSecAttrAccount: "history-v1",
        ]
        var query = identity
        query[kSecReturnData] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data, data.count == 32 {
            return SymmetricKey(data: data)
        }
        // 已有密文时绝不自动替换丢失的密钥，避免后续写入覆盖原存档。
        guard create, status == errSecItemNotFound else { throw StoreError.unavailableKey }
        let key = SymmetricKey(size: .bits256)
        var record = identity
        record[kSecValueData] = key.withUnsafeBytes { Data($0) }
        record[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard SecItemAdd(record as CFDictionary, nil) == errSecSuccess else {
            throw StoreError.unavailableKey
        }
        return key
    }
}

private final class Database {
    private var handle: OpaquePointer?
    private var statements: [String: OpaquePointer] = [:]
    private let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(_ url: URL, readOnly: Bool = false) throws {
        let flags = readOnly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE
        guard sqlite3_open_v2(url.path, &handle, flags, nil) == SQLITE_OK else {
            sqlite3_close(handle)
            handle = nil
            throw StoreError.database
        }
        sqlite3_busy_timeout(handle, 1000)
        guard !readOnly else { return }
        try execute(
            """
            PRAGMA secure_delete = ON;
            CREATE TABLE IF NOT EXISTS clips (
                id TEXT PRIMARY KEY,
                payload BLOB NOT NULL,
                sealed INTEGER NOT NULL,
                text_time REAL,
                text_source TEXT,
                text_bundle TEXT
            );
            CREATE TABLE IF NOT EXISTS bodies (
                id TEXT PRIMARY KEY,
                payload BLOB NOT NULL,
                sealed INTEGER NOT NULL
            );
            """)
        // 旧表的新增字段留空，原先的 plist 和密文仍按原协议读取。
        var columns = Set<String>()
        try rows("PRAGMA table_info(clips)") { row in
            columns.insert(String(cString: sqlite3_column_text(row, 1)))
        }
        if !columns.contains("text_time") {
            try execute(
                """
                BEGIN IMMEDIATE;
                ALTER TABLE clips ADD COLUMN text_time REAL;
                ALTER TABLE clips ADD COLUMN text_source TEXT;
                ALTER TABLE clips ADD COLUMN text_bundle TEXT;
                COMMIT;
                """)
        }
    }

    deinit {
        for statement in statements.values { sqlite3_finalize(statement) }
        sqlite3_close(handle)
    }

    func execute(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw StoreError.database }
    }

    // 批量迁移和首次归档共享预编译语句；及时清除绑定以释放上一次的大对象。
    func rows(
        _ sql: String, value: String? = nil, _ body: (OpaquePointer) throws -> Void = { _ in }
    ) throws {
        let stmt = try statement(sql)
        defer { reset(stmt) }
        if let value, sqlite3_bind_text(stmt, 1, value, -1, copy) != SQLITE_OK { throw StoreError.database }
        while true {
            switch sqlite3_step(stmt) {
            case SQLITE_ROW: try body(stmt)
            case SQLITE_DONE: return
            default: throw StoreError.database
            }
        }
    }

    private func statement(_ sql: String) throws -> OpaquePointer {
        if let stmt = statements[sql] { return stmt }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw StoreError.database
        }
        statements[sql] = stmt
        return stmt
    }

    private func reset(_ stmt: OpaquePointer) {
        sqlite3_reset(stmt)
        sqlite3_clear_bindings(stmt)
    }

    // 明文短文本直接绑定 UTF-8。显式传字节长度，保留嵌入的 NUL、换行和组合字符。
    func putText(_ clip: Clip) throws {
        let stmt = try statement(
            """
            INSERT INTO clips (id, payload, sealed, text_time, text_source, text_bundle)
            VALUES (?, ?, 0, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                payload = excluded.payload,
                sealed = 0,
                text_time = excluded.text_time,
                text_source = excluded.text_source,
                text_bundle = excluded.text_bundle
            """)
        defer { reset(stmt) }
        guard sqlite3_bind_text(stmt, 1, clip.id.uuidString, -1, copy) == SQLITE_OK,
            sqlite3_bind_double(stmt, 3, clip.date.timeIntervalSinceReferenceDate) == SQLITE_OK,
            sqlite3_bind_text(stmt, 4, clip.source, Int32(clip.source.utf8.count), copy) == SQLITE_OK
        else { throw StoreError.database }
        if let bundle = clip.bundle {
            guard sqlite3_bind_text(stmt, 5, bundle, Int32(bundle.utf8.count), copy) == SQLITE_OK else {
                throw StoreError.database
            }
        }
        let text = clip.preview
        try text.withCString { pointer in
            defer { sqlite3_clear_bindings(stmt) }
            guard sqlite3_bind_blob(stmt, 2, pointer, Int32(text.utf8.count), nil) == SQLITE_OK,
                sqlite3_step(stmt) == SQLITE_DONE
            else { throw StoreError.database }
        }
    }

    static func string(_ row: OpaquePointer, _ column: Int32) throws -> String {
        guard let raw = sqlite3_column_text(row, column) else { throw StoreError.invalidRecord }
        let buffer = UnsafeBufferPointer(start: raw, count: Int(sqlite3_column_bytes(row, column)))
        guard let result = String(bytes: buffer, encoding: .utf8) else { throw StoreError.invalidRecord }
        return result
    }

    func put(_ bytes: Data, id: UUID, encrypted: Bool, large: Bool = false) throws {
        let table = large ? "bodies" : "clips"
        // 收藏、加标签或启用加密后返回完整记录，不能残留明文来源。
        let clearText = large ? "" : ", text_time = NULL, text_source = NULL, text_bundle = NULL"
        let stmt = try statement(
            """
            INSERT INTO \(table) (id, payload, sealed)
            VALUES (?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                payload = excluded.payload,
                sealed = excluded.sealed\(clearText)
            """)
        defer { reset(stmt) }
        guard sqlite3_bind_text(stmt, 1, id.uuidString, -1, copy) == SQLITE_OK,
            sqlite3_bind_int(stmt, 3, encrypted ? 1 : 0) == SQLITE_OK
        else { throw StoreError.database }
        try bytes.withUnsafeBytes { raw in
            // SQLITE_STATIC 的生命周期仅覆盖本次 step。
            defer { sqlite3_clear_bindings(stmt) }
            guard sqlite3_bind_blob(stmt, 2, raw.baseAddress, Int32(raw.count), nil) == SQLITE_OK,
                sqlite3_step(stmt) == SQLITE_DONE
            else { throw StoreError.database }
        }
    }

    func body(_ id: UUID, key: SymmetricKey?) throws -> Data {
        var data: Data?
        try rows("SELECT payload, sealed FROM bodies WHERE id = ?", value: id.uuidString) { row in
            guard let raw = sqlite3_column_blob(row, 0) else { throw StoreError.invalidRecord }
            let bytes = Data(bytes: raw, count: Int(sqlite3_column_bytes(row, 0)))
            if sqlite3_column_int(row, 1) == 1 {
                guard let key else { throw StoreError.unavailableKey }
                data = try AES.GCM.open(
                    AES.GCM.SealedBox(combined: bytes), using: key,
                    authenticating: Data("body:\(id.uuidString)".utf8)
                )
            } else {
                data = bytes
            }
        }
        guard let data else { throw StoreError.invalidRecord }
        return data
    }

    var hasIndex: Bool {
        get throws {
            var found = false
            try rows("SELECT 1 FROM sqlite_master WHERE name = 'clip_search'") { _ in found = true }
            return found
        }
    }

    func index(_ clip: Clip) throws {
        guard clip.indexable else { return }
        let body = [
            clip.source, clip.preview, clip.snippetTitle, clip.recognized,
            clip.tags?.joined(separator: " "), clip.kind == .file ? clip.title : nil,
        ].compactMap { $0 }.joined(separator: "\n")
        let stmt = try statement(
            """
            INSERT INTO clip_search (rowid, body)
            SELECT rowid, ? FROM clips WHERE id = ?
            """)
        defer { reset(stmt) }
        guard sqlite3_bind_text(stmt, 1, body, Int32(body.utf8.count), copy) == SQLITE_OK,
            sqlite3_bind_text(stmt, 2, clip.id.uuidString, -1, copy) == SQLITE_OK,
            sqlite3_step(stmt) == SQLITE_DONE
        else { throw StoreError.database }
    }

    func removeIndex(_ id: UUID) throws {
        try rows(
            "DELETE FROM clip_search WHERE rowid = (SELECT rowid FROM clips WHERE id = ?)",
            value: id.uuidString
        )
    }
}

// 绝大多数记录没有修订号，不必再为每个条目存一份重复的 UUID。
struct ArchiveVersions {
    private(set) var ids = Set<UUID>()
    private var revisions: [UUID: UUID] = [:]

    mutating func reserveCapacity(_ count: Int) {
        ids.reserveCapacity(count)
    }

    @discardableResult
    mutating func record(_ id: UUID, revision: UUID?) -> Bool {
        let inserted = ids.insert(id).inserted
        if revision != nil || !inserted { revisions[id] = revision }
        return inserted
    }

    mutating func remove(_ id: UUID) {
        ids.remove(id)
        revisions.removeValue(forKey: id)
    }

    func contains(_ id: UUID, revision: UUID?) -> Bool {
        ids.contains(id) && revisions[id] == revision
    }
}

struct ArchiveMatches {
    let ids: Set<UUID>
    let versions: ArchiveVersions
    let dates: Set<Date>
    let snapshotID: UUID

    func includes(_ clip: Clip) -> Bool {
        !clip.indexable || !versions.contains(clip.id, revision: clip.revision) || ids.contains(clip.id)
    }
}

extension Clip {
    // 长正文始终走后台原文匹配，避免长单行造成三元索引膨胀。
    var indexable: Bool { !isTemporary && searchBytes <= Self.inlineLimit }
}

final class Archive {
    private let queue = DispatchQueue(label: "ClipLite.archive", qos: .utility)
    private let folder: URL
    private let keyProvider: (Bool) throws -> SymmetricKey
    private var key: SymmetricKey?
    private var database: URL { folder.appending(path: "history.sqlite") }
    private var versions = ArchiveVersions()
    private var legacy: [URL] = []
    private var blocked = false
    private var indexed = false
    private var migrate = false
    private var upgradeText = false
    private var snapshotID = UUID()
    var needsMigration: Bool { queue.sync { migrate || upgradeText || !legacy.isEmpty } }
    private(set) var encrypted = false

    init(
        folder: URL = URL.applicationSupportDirectory.appending(path: "ClipLite/History"),
        keyProvider: @escaping (Bool) throws -> SymmetricKey = HistoryKey.load
    ) {
        self.folder = folder
        self.keyProvider = keyProvider
    }

    private func bind(_ clip: Clip) {
        let id = clip.id
        clip.payload?.bind { [database, key] in
            try Database(database, readOnly: true).body(id, key: key)
        }
    }

    func load(limit: Int = 2000, capacityMiB: Int = 96) throws -> History {
        try queue.sync {
            do {
                let manager = FileManager.default
                var clips: [HistorySlot] = []
                var legacyIDs = Set<UUID>()
                versions = ArchiveVersions()
                encrypted = false
                indexed = false
                migrate = false
                upgradeText = false
                snapshotID = UUID()
                var lastOrigin: TextOrigin?
                let decoder = PropertyListDecoder()
                if manager.fileExists(atPath: database.path) {
                    let db = try Database(database)
                    indexed = try db.hasIndex
                    try db.rows("SELECT count(*) FROM clips") { row in
                        let count = Int(sqlite3_column_int64(row, 0))
                        clips.reserveCapacity(count)
                        versions.reserveCapacity(count)
                    }
                    try db.rows(
                        """
                        SELECT id, payload, sealed, text_time, text_source, text_bundle
                        FROM clips
                        """
                    ) { row in
                        guard let raw = sqlite3_column_blob(row, 1),
                            let text = sqlite3_column_text(row, 0),
                            let id = UUID(uuidString: String(cString: text))
                        else { throw StoreError.invalidRecord }
                        let sealed = sqlite3_column_int(row, 2)
                        let length = Int(sqlite3_column_bytes(row, 1))
                        if sqlite3_column_type(row, 3) != SQLITE_NULL {
                            let stamp = sqlite3_column_double(row, 3)
                            guard sealed == 0, stamp.isFinite, (1...Clip.inlineLimit).contains(length),
                                versions.record(id, revision: nil)
                            else { throw StoreError.invalidRecord }
                            let bundle = sqlite3_column_type(row, 5) == SQLITE_NULL
                                ? nil : try Database.string(row, 5)
                            let origin = TextOrigin.make(try Database.string(row, 4), bundle, reusing: lastOrigin)
                            lastOrigin = origin
                            clips.append(
                                .text(id, Date(timeIntervalSinceReferenceDate: stamp), try Database.string(row, 1), origin)
                            )
                            return
                        }
                        var bytes = Data(bytes: raw, count: length)
                        if sealed == 1 {
                            if key == nil { key = try keyProvider(false) }
                            guard let key else { throw StoreError.unavailableKey }
                            bytes = try AES.GCM.open(
                                AES.GCM.SealedBox(combined: bytes), using: key,
                                authenticating: Data(id.uuidString.utf8)
                            )
                            encrypted = true
                        }
                        var clip = try decoder.decode(Clip.self, from: bytes)
                        guard clip.id == id, !clip.isTemporary, versions.record(id, revision: clip.revision) else {
                            throw StoreError.invalidRecord
                        }
                        if clip.payload != nil {
                            // 仅分离原件的记录需要额外核对 bodies，避免百万次无效联表查找。
                            var bodySealed: Int32?
                            try db.rows("SELECT sealed FROM bodies WHERE id = ?", value: id.uuidString) {
                                bodySealed = sqlite3_column_int($0, 0)
                            }
                            guard bodySealed == sealed else { throw StoreError.invalidRecord }
                            bind(clip)
                        } else if clip.splitLegacyPayload() {
                            migrate = true
                        }
                        let slot = HistorySlot(clip, reusing: lastOrigin)
                        if let origin = slot.origin {
                            lastOrigin = origin
                            if sealed == 0 { upgradeText = true }
                        }
                        clips.append(slot)
                    }
                    if indexed == encrypted { migrate = true }
                }
                if manager.fileExists(atPath: folder.path) {
                    legacy = try manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
                        .filter { $0.pathExtension == "clip" }
                    for file in legacy {
                        var clip = try decoder.decode(Clip.self, from: Data(contentsOf: file))
                        _ = clip.splitLegacyPayload()
                        guard !clip.isTemporary, clip.payload?.isResident != false else {
                            throw StoreError.invalidRecord
                        }
                        if versions.ids.contains(clip.id) { continue }
                        if legacyIDs.insert(clip.id).inserted {
                            clips.append(HistorySlot(clip))
                        } else {
                            guard let index = clips.firstIndex(where: { $0.clip.id == clip.id }),
                                clips[index].clip.sameContent(as: clip)
                            else { throw StoreError.invalidRecord }
                            if clip.favorite {
                                var previous = clips[index].clip
                                previous.favorite = true
                                clips[index] = HistorySlot(previous)
                            }
                        }
                    }
                }
                blocked = false
                clips.sort { $0.date < $1.date }
                let ordered = indexed && !migrate && !encrypted && !upgradeText && legacy.isEmpty
                let history = History(
                    restoring: clips, limit: limit, capacityMiB: capacityMiB, snapshotID: ordered ? snapshotID : nil
                )
                if history.entries.count != clips.count { migrate = true }
                return history
            } catch {
                blocked = true
                throw error
            }
        }
    }

    // 只用必需的字面量缩小候选集；未提交、加密、容错、短词均保留原有路径。
    func candidates(_ word: String) -> ArchiveMatches? {
        queue.sync {
            guard indexed, !blocked, !encrypted else { return nil }
            do {
                let db = try Database(database, readOnly: true)
                var ids = Set<UUID>()
                var dates = Set<Date>()
                try db.rows(
                    """
                    SELECT clips.id, clips.text_time
                    FROM clip_search
                    JOIN clips ON clips.rowid = clip_search.rowid
                    WHERE clip_search MATCH ?
                    """, value: "\"" + word.replacingOccurrences(of: "\"", with: "\"\"") + "\""
                ) { row in
                    guard let text = sqlite3_column_text(row, 0),
                        let id = UUID(uuidString: String(cString: text))
                    else { throw StoreError.invalidRecord }
                    ids.insert(id)
                    if ids.count <= 2048 && sqlite3_column_type(row, 1) != SQLITE_NULL {
                        dates.insert(Date(timeIntervalSinceReferenceDate: sqlite3_column_double(row, 1)))
                    }
                }
                return ArchiveMatches(ids: ids, versions: versions, dates: dates, snapshotID: snapshotID)
            } catch {
                return nil
            }
        }
    }

    func sync<C: Collection>(_ entries: C, encrypt: Bool = false, failure: @escaping () -> Void)
    where C.Element == Clip {
        if let rows = entries as? HistoryRows {
            saveSnapshot(rows.persistable(), encrypt: encrypt, failure: failure)
        } else {
            saveSnapshot(entries.filter { !$0.isTemporary }, encrypt: encrypt, failure: failure)
        }
    }

    private func saveSnapshot<C: Collection>(_ entries: C, encrypt: Bool, failure: @escaping () -> Void)
    where C.Element == Clip {
        enqueue(failure) {
            let removed = Array(self.versions.ids.subtracting(entries.lazy.map(\.id)))
            try self.store(entries, removed: removed, encrypt: encrypt, full: true)
        }
    }

    func append(_ entries: [Clip], removing ids: [UUID], encrypt: Bool, failure: @escaping () -> Void) {
        let persistable = entries.filter { !$0.isTemporary }
        guard !persistable.isEmpty || !ids.isEmpty else { return }
        enqueue(failure) {
            try self.store(persistable, removed: ids, encrypt: encrypt, full: false)
        }
    }

    private func enqueue(_ failure: @escaping () -> Void, body: @escaping () throws -> Void) {
        queue.async {
            do {
                guard !self.blocked else { throw StoreError.database }
                try body()
            } catch {
                DispatchQueue.main.async { failure() }
            }
        }
    }

    private func store<C: Collection>(_ entries: C, removed: [UUID], encrypt: Bool, full: Bool) throws
    where C.Element == Clip {
        let manager = FileManager.default
        // 已有条目的改写、重排和删除使旧快照失效；追加不会改变有序前缀。
        if full || !removed.isEmpty || entries.contains(where: { versions.ids.contains($0.id) }) {
            snapshotID = UUID()
        }
        if full && entries.isEmpty {
            if manager.fileExists(atPath: database.path) { try manager.removeItem(at: database) }
            versions = ArchiveVersions()
            encrypted = false
            indexed = false
        } else {
            try manager.createDirectory(
                at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
            )
            if encrypt && key == nil { key = try keyProvider(true) }
            let db = try Database(database)
            let rebuild = migrate || encrypted != encrypt || (!encrypt && !indexed)
            guard full || !rebuild || versions.ids.isEmpty else { throw StoreError.database }
            let deleted = Set(removed)
            let encoder = PropertyListEncoder()
            encoder.userInfo[ClipPayload.metadataOnly] = true
            try db.execute("BEGIN IMMEDIATE")
            do {
                // 索引只为明文库建立，切换加密时在同一个事务内销毁所有 FTS 表。
                if rebuild {
                    try db.execute("DROP TABLE IF EXISTS clip_search")
                    if !encrypt {
                        try db.execute("CREATE VIRTUAL TABLE clip_search USING fts5(body, tokenize='trigram')")
                    }
                }
                for id in removed {
                    if !encrypt && !rebuild { try db.removeIndex(id) }
                    try db.rows("DELETE FROM bodies WHERE id = ?", value: id.uuidString)
                    try db.rows("DELETE FROM clips WHERE id = ?", value: id.uuidString)
                }
                for clip in entries {
                    let exists = versions.ids.contains(clip.id) && !deleted.contains(clip.id)
                    if !rebuild && exists && versions.contains(clip.id, revision: clip.revision) {
                        // 只改写旧的明文文本，内容未变时沿用已有 FTS 行号和索引。
                        if upgradeText && !encrypt && clip.isSimpleText { try db.putText(clip) }
                        continue
                    }
                    if exists && !encrypt && !rebuild { try db.removeIndex(clip.id) }
                    if !encrypt && clip.isSimpleText {
                        try db.putText(clip)
                    } else {
                        if clip.kind == .text || clip.kind == .link {
                            clip.payload?.prepareSearch()
                        }
                        let bytes = try encoder.encode(clip)
                        let stored = try protect(bytes, id: clip.id.uuidString, encrypt: encrypt)
                        try db.put(stored, id: clip.id, encrypted: encrypt)
                    }
                    if let payload = clip.payload, rebuild || !exists {
                        // 切换加密时通过当前事务读旧原件，不能另开连接等自己的写锁。
                        let raw = try payload.isResident || !exists
                            ? payload.read() : db.body(clip.id, key: key)
                        let body = try protect(raw, id: "body:" + clip.id.uuidString, encrypt: encrypt)
                        try db.put(body, id: clip.id, encrypted: encrypt, large: true)
                    }
                    if !encrypt { try db.index(clip) }
                }
                try db.execute("COMMIT")
            } catch {
                try? db.execute("ROLLBACK")
                throw error
            }
            for id in removed { versions.remove(id) }
            for entry in entries {
                versions.record(entry.id, revision: entry.revision)
                if entry.payload != nil { bind(entry) }
            }
            encrypted = encrypt
            indexed = !encrypt
        }
        migrate = false
        if full { upgradeText = false }
        // 只移除已成功导入的旧文件；事务失败时保留旧版数据。
        for file in legacy where manager.fileExists(atPath: file.path) { try manager.removeItem(at: file) }
        legacy.removeAll()
        if full && entries.isEmpty, (try? manager.contentsOfDirectory(atPath: folder.path))?.isEmpty == true {
            try manager.removeItem(at: folder)
        }
    }

    private func protect(_ bytes: Data, id: String, encrypt: Bool) throws -> Data {
        guard encrypt else { return bytes }
        guard let key, let sealed = try AES.GCM.seal(
            bytes, using: key, authenticating: Data(id.utf8)
        ).combined else { throw StoreError.unavailableKey }
        return sealed
    }

    // 在归档队列尾部读元数据，避免界面等待 SQLite 写入或为统计读取文件内容。
    func diskUsage(snippets: URL?) async -> (database: Int, snippets: Int) {
        await withCheckedContinuation { continuation in
            queue.async { [database] in
                func size(_ url: URL?) -> Int {
                    guard let url else { return 0 }
                    return (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                }
                continuation.resume(returning: (size(database), size(snippets)))
            }
        }
    }

    func finish() { queue.sync {} }
}
