import AppKit
import CryptoKit
import SQLite3

extension Smoke {
    static func checkHistoryRestart() throws {
        for encrypted in [false, true] {
            let suite = "ClipLite.Restart." + UUID().uuidString
            let defaults = UserDefaults(suiteName: suite)!
            let folder = FileManager.default.temporaryDirectory.appending(path: suite)
            defer {
                defaults.removePersistentDomain(forName: suite)
                try? FileManager.default.removeItem(at: folder)
            }
            let key = SymmetricKey(size: .bits256)
            func launch() -> PanelModel {
                let archive = Archive(folder: folder, keyProvider: { _ in key })
                return PanelModel(defaults: defaults, archive: archive, snippetFile: nil)
            }

            // 首次开启需保存当前历史；重启还原同一个开关时则必须先读存档。
            let first = launch()
            let clip = Clip.plain("跨启动保留的历史")
            first.add(clip, keepSelection: false)
            first.encryptHistory = encrypted
            first.persistent = true
            first.finish()

            let second = launch()
            precondition(second.persistent && second.encryptHistory == encrypted)
            precondition(second.results.map(\.id) == [clip.id] && second.selected?.text == clip.text)
            second.finish()

            let disk = Archive(folder: folder, keyProvider: { _ in key })
            let restored = try disk.load()
            precondition(disk.encrypted == encrypted && restored.entries.map(\.id) == [clip.id])
        }
        print("重启：明文和加密历史在恢复偏好后均可读，存档仍保留")
    }

    static func checkStorage(_ png: Data) throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let key = SymmetricKey(size: .bits256)
        let archive = Archive(folder: root, keyProvider: { _ in key })
        let model = PanelModel(defaults: nil, archive: archive)
        defer { model.finish() }
        model.persistent = true
        let text = String(repeating: "示例行", count: 10000) + "末尾验证词"
        let long = Clip.plain(text)
        let image = Clip(kind: .image, text: "合成图", data: png)
        let short = Clip.plain("索引记录12345")
        for clip in [long, image, short] { model.add(clip, keepSelection: false) }
        archive.finish()
        precondition(long.payload?.isResident == false && image.payload?.isResident == false)
        precondition(archive.candidates("索引记录")?.ids == [short.id])
        for term in ["末尾验证词", "索引记录"] {
            model.query = term
            waitForSearch(model)
            precondition(model.resultCount == 1 && model.selected?.text.contains(term) == true)
        }
        model.query = ""
        model.annotate(image.id, tags: ["标签"], text: "图片识别词")
        model.favorite(long)
        archive.finish()
        precondition(archive.candidates("图片识别词")?.ids == [image.id])
        model.encryptHistory = true
        archive.finish()
        let reopened = Archive(folder: root, keyProvider: { _ in key })
        let restored = try reopened.load()
        precondition(reopened.encrypted && reopened.candidates("图片识别词") == nil)
        precondition(restored.entries[1].data == png && restored.entries[2].text == text)
        precondition(restored.entries[2].favorite && !restored.entries[2].payload!.isResident)
        model.encryptHistory = false
        archive.finish()
        precondition(long.text == text && image.data == png)
        model.remove(long)
        archive.finish()
        precondition(model.deletion?.clip.text == text)
        model.undoDeletion()
        archive.finish()
        precondition(model.history.entries.last?.text == text)
        model.persistent = false
        archive.finish()
        precondition(!FileManager.default.fileExists(atPath: root.path))
        precondition(long.text == text && image.data == png && model.archiveWarning.isEmpty)

        // 构造老版 SQLite 的内联图片，校验升级后原件、标签和收藏均能回读。
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appending(path: "history.sqlite")
        var db: OpaquePointer?
        precondition(sqlite3_open(url.path, &db) == SQLITE_OK)
        let encoder = PropertyListEncoder()
        let bytes = try encoder.encode(image)
        var fields = try PropertyListSerialization.propertyList(from: bytes, format: nil) as! [String: Any]
        fields.removeValue(forKey: "payload")
        fields["data"] = png
        fields["favorite"] = true
        fields["tags"] = ["历史"]
        let raw = try PropertyListSerialization.data(fromPropertyList: fields, format: .binary, options: 0)
        let hex = raw.map { String(format: "%02x", $0) }.joined()
        let sql = """
            CREATE TABLE clips (id TEXT PRIMARY KEY, payload BLOB NOT NULL, sealed INTEGER NOT NULL);
            INSERT INTO clips (id, payload, sealed)
            VALUES ('\(image.id.uuidString)', X'\(hex)', 0);
            """
        precondition(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
        sqlite3_close(db)
        let old = Archive(folder: root)
        let legacy = try old.load()
        precondition(old.needsMigration && legacy.entries.first?.data == png)
        old.sync(legacy.entries) { fatalError("内联迁移失败") }
        old.finish()
        let upgraded = try Archive(folder: root).load()
        let clip = upgraded.entries.first!
        precondition(clip.payload?.isResident == false && clip.favorite && clip.tags == ["历史"])
        precondition(clip.data == png)

        model.clear(includeFavorites: true)
        for i in 0..<600 { model.add(.plain("分页样本\(i)"), keepSelection: false) }
        precondition(model.results.count == 256 && model.resultCount == 600)
        model.selectedID = model.results.last?.id
        model.move(1)
        precondition(model.selected?.text == "分页样本343")
        model.loadNextPage()
        precondition(model.results.map(\.id) == model.history.entries.map(\.id))
        model.query = "分页样本"
        waitForSearch(model)
        precondition(model.results.count == 256 && model.resultCount == 600)
        print("存储：旧版 SQLite 迁移、延迟原件、加密切换、索引、撤销、仅内存及分页通过")
    }
}

extension Smoke {
    static func checkCompactHistory() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let key = SymmetricKey(size: .bits256)
        let archive = Archive(folder: folder, keyProvider: { _ in key })
        let model = PanelModel(defaults: nil, archive: archive)
        defer { model.finish() }
        model.persistent = true
        model.historyLimit = 10000
        let reference = Date(timeIntervalSinceReferenceDate: 800000000.375)
        let source = "来源\u{0}应用"
        let bundle = "local.cliplite.source-retention-sample"
        // 时间重复且写入顺序与日期不一致，验证候选定位不是按 SQLite 行号猜测。
        let clips = (0..<4200).map { i in
            Clip(
                kind: .text, text: "普通文本\(100000 + i)\u{0}🌊e\u{301}",
                source: source, bundle: bundle, date: reference.addingTimeInterval(Double(i % 13))
            )
        }
        let body = String(repeating: "a", count: 80000) + "跨页验证456789"
        let large = Clip.plain(body)
        var rich = Clip.plain("保留格式123456")
        rich.rtf = Data("测试 RTF".utf8)
        archive.sync(clips + [large, rich]) { fatalError("紧凑存储失败") }
        archive.finish()
        model.history = try archive.load(limit: 10000)
        model.refresh()
        precondition(!archive.needsMigration && model.resultCount == 4202)
        for i in [0, 1234, 4199] {
            model.query = String(100000 + i)
            waitForSearch(model)
            let result = model.selected!
            precondition(result.id == clips[i].id && result.date == clips[i].date)
            precondition(result.text.utf8.elementsEqual(clips[i].text.utf8))
            precondition(result.source == source && result.bundle == bundle)
        }
        model.query = "123456"
        waitForSearch(model)
        precondition(model.selected?.rtf == rich.rtf)
        model.query = "456789"
        waitForSearch(model)
        precondition(model.selected?.id == large.id)
        let payload = model.selected!.payload!
        precondition(!payload.isResident && payload.mayContain(Data("页验证".utf8)))
        precondition(!payload.mayContain(Data("9999".utf8)))

        // 新增但未写盘的记录、旧快照以及修订号变化都不能被旧索引过滤掉。
        let extra = Clip(kind: .text, text: "未提交101234", date: .distantPast)
        model.history.add(extra)
        model.query = "101234"
        waitForSearch(model)
        precondition(model.results.map(\.id) == [extra.id, clips[1234].id])
        model.query = ""
        model.annotate(clips[1234].id, tags: ["新标签词"])
        model.query = "新标签词"
        waitForSearch(model)
        precondition(model.selected?.id == clips[1234].id)
        model.query = ""
        model.favorite(clips[1234])
        archive.finish()
        let updated = try archive.load(limit: 10000)
        let edited = updated.entries.first { $0.id == clips[1234].id }
        precondition(edited?.favorite == true && edited?.tags == ["新标签词"])
        model.encryptHistory = true
        archive.finish()
        let raw = try Data(contentsOf: folder.appending(path: "history.sqlite"))
        precondition(raw.range(of: Data(bundle.utf8)) == nil)
        precondition(raw.range(of: Data("普通文本100123".utf8)) == nil)
        let sealed = try archive.load(limit: 10000)
        precondition(archive.encrypted && sealed.entries.count == updated.entries.count)
        precondition(sealed.entries.first { $0.id == large.id }?.text == body)
        model.encryptHistory = false
        archive.finish()
        let plain = try archive.load(limit: 10000)
        precondition(plain.entries.map(\.id) == sealed.entries.map(\.id))
        precondition(archive.candidates("新标签词")?.ids == [clips[1234].id])
        precondition(model.archiveWarning.isEmpty)
        try checkInlineUpgrade()
        print("紧凑历史：同时间戳、Unicode、原件预筛、未写入记录、标签、收藏与加密往返通过")
    }

    static func checkInlineUpgrade() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let entry = Clip.plain("升级前数据456789")
        let archive = Archive(folder: folder)
        archive.sync([entry]) { fatalError("版本兼容测试写入失败") }
        archive.finish()

        // 保持现有 FTS 行号，模拟上一构建使用 plist 存储明文短记录的数据库。
        let url = folder.appending(path: "history.sqlite")
        let bytes = try PropertyListEncoder().encode(entry)
        let hex = bytes.map { String(format: "%02x", $0) }.joined()
        var db: OpaquePointer?
        precondition(sqlite3_open(url.path, &db) == SQLITE_OK)
        let sql = """
            UPDATE clips
            SET payload = X'\(hex)',
                text_time = NULL,
                text_source = NULL,
                text_bundle = NULL
            WHERE id = '\(entry.id.uuidString)'
            """
        precondition(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
        sqlite3_close(db)
        let old = try archive.load()
        precondition(archive.needsMigration && old.entries.first?.text == entry.text)
        archive.sync(old.entries) { fatalError("旧文本升级失败") }
        archive.finish()
        let updated = try archive.load()
        precondition(!archive.needsMigration && updated.entries.first?.text == entry.text)
        precondition(archive.candidates("456789")?.ids == [entry.id])
    }
}
