import AppKit
import CryptoKit

extension Smoke {
    static func checkUpgrade(_ png: Data) throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try checkUpdatePolicy()
        try checkArchive(folder)
        try checkSnippets(folder)
        try checkSearch(png)
        try checkUtilities(png)
        print("升级迁移、加密归档、片段、搜索语法、文本处理、图片和二维码测试通过")
    }

    static func checkUpdatePolicy() throws {
        // 正式版必须同时校验更新源和压缩包，不能因后续配置改动退回静默更新。
        let data = try Data(contentsOf: URL(fileURLWithPath: "Support/Info.plist"))
        guard let info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
            let encoded = info["SUPublicEDKey"] as? String,
            let key = Data(base64Encoded: encoded)
        else {
            fatalError("缺少更新公钥")
        }
        _ = try Curve25519.Signing.PublicKey(rawRepresentation: key)
        precondition(info["SUEnableAutomaticChecks"] as? Bool == false)
        precondition(info["SUAllowsAutomaticUpdates"] as? Bool == false)
        precondition(info["SUVerifyUpdateBeforeExtraction"] as? Bool == true)
        precondition(info["SURequireSignedFeed"] as? Bool == true)
        precondition(info["SURequireFeedBundleIdentifier"] as? Bool == true)
        precondition(info["SUSignedFeedFailureExpirationInterval"] as? Int == 0)
        precondition((info["SUFeedURL"] as? String)?.hasPrefix("https://") == true)
    }

    static func checkArchive(_ root: URL) throws {
        let folder = root.appending(path: "History")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "old.clip")
        let entry = Clip.plain("migration example 123")
        try PropertyListEncoder().encode(entry).write(to: file)
        // 只使用测试进程生成的临时密钥，绝不访问用户的钥匙串。
        let key = SymmetricKey(size: .bits256)
        let old = Archive(folder: folder, keyProvider: { _ in key })
        var history = try old.load()
        precondition(history.entries.first?.text == entry.text)
        old.sync(history.entries) { fatalError("迁移失败") }
        old.finish()
        precondition(!FileManager.default.fileExists(atPath: file.path))
        history.toggleFavorite(entry.id)
        history.annotate(entry.id, tags: ["测试"])
        old.sync(history.entries, encrypt: true) { fatalError("加密失败") }
        old.finish()
        let reopened = Archive(folder: folder, keyProvider: { _ in key })
        let restored = try reopened.load()
        precondition(reopened.encrypted && restored.entries.first?.favorite == true)
        precondition(restored.entries.first?.tags == ["测试"])
        let locked = Archive(folder: folder, keyProvider: { _ in throw StoreError.unavailableKey })
        do {
            _ = try locked.load()
            fatalError("不应读取未解锁的历史")
        } catch StoreError.unavailableKey {}
        var rejected = false
        locked.sync([]) { rejected = true }
        locked.finish()
        RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        precondition(rejected)
        let preserved = try reopened.load()
        precondition(preserved.entries.first?.text == entry.text)
        reopened.sync(restored.entries) { fatalError("关闭加密失败") }
        reopened.finish()
        let plain = try Archive(folder: folder, keyProvider: { _ in throw StoreError.unavailableKey }).load()
        precondition(plain.entries.first?.text == entry.text)
    }

    static func checkSnippets(_ root: URL) throws {
        let model = PanelModel(defaults: nil)
        let file = root.appending(path: "Snippets.json")
        model.snippetFile = file
        model.beginSnippet()
        model.snippetDraft = Snippet(
            name: "会议记录", group: "工作", tags: "会议,日程 会议", body: "{{date}} 反馈 {{clipboard}}"
        )
        model.snippetDraft.slot = 3
        model.saveSnippet()
        precondition(model.selected?.shortcutSlot == 3)
        let list = try Snippet.decode(Data(contentsOf: file))
        precondition(list.count == 1 && list[0].clip.tags == ["会议", "日程"])
        precondition(model.category == .snippet && model.selected?.title == "会议记录")
        model.readTemplateClipboard = { "{{time}}" }
        precondition(model.resolve(list[0].clip)?.text.hasSuffix("反馈 {{time}}") == true)
        model.paused = true
        precondition(model.resolve(list[0].clip) == nil)
        model.paused = false
        model.clear()
        precondition(model.snippets.count == 1)
        model.query = "会议 #日程"
        waitForSearch(model)
        precondition(model.results.count == 1)
        model.remove(list[0].clip)
        precondition(model.page == .deleteSnippet)
        model.finishDeleteSnippet()
        precondition(model.snippets.isEmpty)
        let duplicate = try JSONEncoder().encode(list + list)
        precondition((try? Snippet.decode(duplicate)) == nil)
    }

    static func checkSearch(_ png: Data) throws {
        let model = PanelModel(defaults: nil)
        let screenshot = Clip(kind: .image, text: "截图.png", data: png, source: "访达")
        let link = Clip(kind: .link, text: "https://example.com/a", source: "Safari")
        model.add(screenshot, keepSelection: false)
        model.add(link, keepSelection: false)
        model.favorite(link)
        model.annotate(screenshot.id, tags: ["设计"], text: "计划评审")
        for (query, id) in [
            ("app:safari today: url:example", link.id),
            ("img: #设计 评审", screenshot.id),
            ("star: https://example.com", link.id),
            ("tag:设计", screenshot.id),
        ] {
            model.query = query
            waitForSearch(model)
            precondition(model.results.map(\.id) == [id], "筛选失败：\(query)")
        }
        model.query = ""
        model.pauseUntil(Date().addingTimeInterval(0.02))
        precondition(model.paused)
        RunLoop.current.run(until: Date().addingTimeInterval(0.08))
        precondition(!model.paused && model.resumeAt == nil)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        var rich = Clip.plain("ClipLite")
        rich.rtf = Data(#"{\rtf1 ClipLite}"#.utf8)
        precondition(rich.put(on: board))
        precondition(Clip.read(from: board, app: nil)?.rtf == rich.rtf)
        model.add(rich, keepSelection: false)
        model.onUse = { clip, _ in _ = clip.put(on: board) }
        model.run(.plain)
        precondition(board.data(forType: .rtf) == nil && board.string(forType: .string) == rich.text)
    }

    static func checkUtilities(_ png: Data) throws {
        precondition(Clip.plain("验证码为 567890").possiblySensitive)
        precondition(!Clip.plain("普通消息 123").possiblySensitive)
        let value = "剪贴板 🌊 /?=+"
        for pair in [
            (Transformation.encode64, Transformation.decode64), (.urlEncode, .urlDecode), (.unicode, .unescape),
        ] {
            let output = pair.0.apply(value)!
            precondition(pair.1.apply(output) == value)
        }
        precondition(Transformation.pretty.apply("not JSON") == nil)
        precondition(Transformation.minify.apply(#"{ "note": "a b" }"#) == #"{"note":"a b"}"#)
        precondition(Transformation.unique.apply("a\nb\na") == "a\nb")
        precondition(Transformation.xml.apply("<a><b/></a>")?.contains("<a>") == true)
        precondition(Transformation.xml.apply("<!DOCTYPE a><a/>") == nil)
        precondition(Transformation.diff.apply("a", other: "b")?.contains("+ 1  b") == true)
        precondition(
            Transformation.sql.apply("select 'from where' from items")?.contains("'from where'\nFROM") == true)
        precondition(Transformation.snake.apply("clipLiteTool") == "clip_lite_tool")
        precondition(Transformation.camel.apply("clip_lite_tool") == "clipLiteTool")
        guard let qr = MediaTask.qrCode("ClipLite QR 123"), let bytes = MediaTask.encode(qr) else {
            fatalError("二维码生成失败")
        }
        let result = try MediaTask.scanQR(qr)
        precondition(result == "ClipLite QR 123", "二维码回读失败")
        let photo = Clip(kind: .image, text: "one.png", data: png)
        let code = Clip(kind: .image, text: "qr.png", data: bytes)
        let joined = MediaTask.joinImages([photo, code])!
        precondition(joined.height > qr.height && MediaTask.encode(joined, jpeg: true) != nil)
        precondition(MediaTask.joinImages([photo]) == nil)
    }
}
