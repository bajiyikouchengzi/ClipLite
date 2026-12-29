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

    init(_ url: URL) throws {
        guard sqlite3_open(url.path, &handle) == SQLITE_OK else {
            sqlite3_close(handle)
            handle = nil
            throw StoreError.database
        }
        sqlite3_busy_timeout(handle, 1000)
        try execute(
            """
            PRAGMA secure_delete = ON;
            CREATE TABLE IF NOT EXISTS clips (
                id TEXT PRIMARY KEY,
                payload BLOB NOT NULL,
                sealed INTEGER NOT NULL
            );
            """)
    }

    deinit { sqlite3_close(handle) }

    func execute(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw StoreError.database }
    }

    func rows(_ sql: String, _ body: (OpaquePointer) throws -> Void) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw StoreError.database
        }
        defer { sqlite3_finalize(statement) }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: try body(statement)
            case SQLITE_DONE: return
            default: throw StoreError.database
            }
        }
    }

    func put(_ bytes: Data, id: UUID, encrypted: Bool) throws {
        let sql = """
            INSERT OR REPLACE INTO clips (id, payload, sealed)
            VALUES (?, ?, ?)
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK else { throw StoreError.database }
        defer { sqlite3_finalize(stmt) }
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        let bound = bytes.withUnsafeBytes {
            sqlite3_bind_blob(stmt, 2, $0.baseAddress, Int32($0.count), copy)
        }
        guard bound == SQLITE_OK,
            sqlite3_bind_text(stmt, 1, id.uuidString, -1, copy) == SQLITE_OK,
            sqlite3_bind_int(stmt, 3, encrypted ? 1 : 0) == SQLITE_OK,
            sqlite3_step(stmt) == SQLITE_DONE
        else { throw StoreError.database }
    }
}

final class Archive {
    private let queue = DispatchQueue(label: "ClipLite.archive", qos: .utility)
    private let folder: URL
    private let keyProvider: (Bool) throws -> SymmetricKey
    private var key: SymmetricKey?
    private var database: URL { folder.appending(path: "history.sqlite") }
    private var saved = Set<UUID>()
    private var versions: [UUID: UUID] = [:]
    private var legacy: [URL] = []
    private var blocked = false
    var needsMigration: Bool { queue.sync { !legacy.isEmpty } }
    private(set) var encrypted = false

    init(
        folder: URL = URL.applicationSupportDirectory.appending(path: "ClipLite/History"),
        keyProvider: @escaping (Bool) throws -> SymmetricKey = HistoryKey.load
    ) {
        self.folder = folder
        self.keyProvider = keyProvider
    }

    func load(limit: Int = 500, capacityMiB: Int = 48) throws -> History {
        try queue.sync {
            do {
                let manager = FileManager.default
                var clips: [Clip] = []
                var seen = Set<UUID>()
                var ids = Set<UUID>()
                if manager.fileExists(atPath: database.path) {
                    let db = try Database(database)
                    try db.rows("SELECT id, payload, sealed FROM clips") { row in
                        guard let raw = sqlite3_column_blob(row, 1),
                            let text = sqlite3_column_text(row, 0),
                            let id = UUID(uuidString: String(cString: text))
                        else {
                            throw StoreError.invalidRecord
                        }
                        var bytes = Data(bytes: raw, count: Int(sqlite3_column_bytes(row, 1)))
                        if sqlite3_column_int(row, 2) == 1 {
                            if key == nil { key = try keyProvider(false) }
                            guard let key else { throw StoreError.unavailableKey }
                            bytes = try AES.GCM.open(
                                AES.GCM.SealedBox(combined: bytes), using: key,
                                authenticating: Data(id.uuidString.utf8)
                            )
                            encrypted = true
                        }
                        let clip = try PropertyListDecoder().decode(Clip.self, from: bytes)
                        guard clip.id == id, seen.insert(id).inserted else { throw StoreError.invalidRecord }
                        clips.append(clip)
                        ids.insert(id)
                    }
                }
                if manager.fileExists(atPath: folder.path) {
                    legacy = try manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
                        .filter { $0.pathExtension == "clip" }
                    for file in legacy {
                        let clip = try PropertyListDecoder().decode(Clip.self, from: Data(contentsOf: file))
                        if seen.insert(clip.id).inserted {
                            clips.append(clip)
                        } else if !ids.contains(clip.id) {
                            // 上次中断可能同时留下普通/收藏两个版本，不丢弃收藏。
                            guard let index = clips.firstIndex(where: { $0.id == clip.id }),
                                clips[index].text == clip.text, clips[index].data == clip.data
                            else {
                                throw StoreError.invalidRecord
                            }
                            if clip.favorite { clips[index].favorite = true }
                        }
                    }
                }
                saved = ids
                versions = Dictionary(
                    uniqueKeysWithValues: clips.filter { ids.contains($0.id) }.map { ($0.id, $0.revision ?? $0.id) })
                blocked = false
                var history = History(limit: limit, capacityMiB: capacityMiB)
                for clip in clips.sorted(by: { $0.date < $1.date }) { history.add(clip) }
                return history
            } catch {
                blocked = true
                throw error
            }
        }
    }

    func sync(_ entries: [Clip], encrypt: Bool = false, failure: @escaping () -> Void) {
        // 在排队前排除临时记录，避免排队写盘时延长敏感内容的生命周期。
        let persistable = entries.contains(where: \.isTemporary) ? entries.filter { !$0.isTemporary } : entries
        queue.async {
            do {
                guard !self.blocked else { throw StoreError.database }
                try self.store(persistable, encrypt: encrypt)
            } catch {
                DispatchQueue.main.async { failure() }
            }
        }
    }

    private func store(_ entries: [Clip], encrypt: Bool) throws {
        let manager = FileManager.default
        if !entries.isEmpty {
            try manager.createDirectory(
                at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
            )
            if encrypt && key == nil { key = try keyProvider(true) }
            let db = try Database(database)
            let incoming = Set(entries.map(\.id))
            try db.execute("BEGIN IMMEDIATE")
            do {
                // 条目内容不可变；修改元数据时更换标识，只重写变化的记录。
                for id in saved.subtracting(incoming) {
                    try db.execute("DELETE FROM clips WHERE id = '\(id.uuidString)'")
                }
                for entry in entries where versions[entry.id] != (entry.revision ?? entry.id) || encrypted != encrypt
                {
                    var bytes = try PropertyListEncoder().encode(entry)
                    if encrypt {
                        guard let key,
                            let sealed = try AES.GCM.seal(
                                bytes, using: key, authenticating: Data(entry.id.uuidString.utf8)
                            ).combined
                        else { throw StoreError.unavailableKey }
                        bytes = sealed
                    }
                    try db.put(bytes, id: entry.id, encrypted: encrypt)
                }
                try db.execute("COMMIT")
            } catch {
                try? db.execute("ROLLBACK")
                throw error
            }
            versions = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0.revision ?? $0.id) })
            saved = incoming
            encrypted = encrypt
        } else {
            if manager.fileExists(atPath: database.path) { try manager.removeItem(at: database) }
            saved.removeAll()
            versions.removeAll()
            encrypted = false
        }
        // 只移除已成功导入的旧文件；事务失败时保留旧版数据。
        for file in legacy where manager.fileExists(atPath: file.path) { try manager.removeItem(at: file) }
        legacy.removeAll()
        if entries.isEmpty, (try? manager.contentsOfDirectory(atPath: folder.path))?.isEmpty == true {
            try manager.removeItem(at: folder)
        }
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
