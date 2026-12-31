import AppKit

extension Smoke {
    static func checkEfficiency(_ png: Data) throws {
        try checkQueue()
        try checkExports(png)
        try checkCapacity(png)
        checkOCRSearch()
        print("效率：拆分队列、文件导出、模板预览、OCR 拼音、筛选、图片容量与恢复通过")
    }

    static func checkQueue() throws {
        let source = Clip.plain("甲\t乙\r\n甲\t丙")
        let parts = SplitMode.automatic.parts(source.text, custom: "")!
        precondition(parts == ["甲", "乙", "甲", "丙"])
        precondition(SplitMode.newline.parts("一\r二\r\n三", custom: "") == ["一", "二", "三"])
        precondition(SplitMode.comma.parts("甲， 乙,,丙", custom: "") == ["甲", "乙", "丙"])
        precondition(SplitMode.tab.parts(" A\tB ", custom: "") == ["A", "B"])
        precondition(SplitMode.custom.parts("a||b", custom: "||") == ["a", "b"])
        precondition(SplitMode.custom.parts("a||b", custom: "") == nil)
        precondition(SplitMode.comma.parts("a,password: secret", custom: "") == nil)
        precondition(SplitMode.comma.parts(String(repeating: "a,", count: 201), custom: "") == nil)
        var queue = PasteSequence(source: source, parts: parts)!
        precondition(Set(queue.ids).count == 4)
        queue.move(1, by: -1)
        precondition(queue.part(queue.current)?.text == "乙")
        queue.select(2)
        queue.remove(0)
        precondition(queue.index == 1 && queue.progress == "2/3")
        let model = PanelModel(defaults: nil)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let app = AppDelegate(model: model, board: board)
        model.add(source, keepSelection: false)
        model.accessCheck = { _ in .keyboard }
        model.updateAccess(nil)
        model.registerSequence = { _ in true }
        model.run(.split)
        precondition(model.page == .split && model.toolSourceID == source.id)
        model.startSequence(queue)
        precondition(model.sequence?.progress == "2/3" && model.page == nil)
        let first = queue.part(queue.current)!
        app.commitPaste(first, sequential: true, expectedCount: board.changeCount) { $0(true) }
        precondition(board.string(forType: .string) == "甲" && model.sequence?.progress == "3/3")
        app.commitPaste(first, sequential: true, expectedCount: board.changeCount) { _ in fatalError("过期步骤") }
        model.run(.queue)
        precondition(model.page == .queue && model.history.entries.count == 1)
        model.remove(source)
        precondition(model.sequence == nil && model.page == nil)
    }

    static func checkExports(_ png: Data) throws {
        let model = PanelModel(defaults: nil)
        defer { model.finish() }
        let clip = Clip.plain("中文 🌊\n第二行")
        precondition(ClipFile(clip, base: "../目标", ext: "txt") == nil)
        precondition(ClipFile(clip, base: "测试", ext: "exe") == nil)
        precondition(ClipFile(.plain("验证码 123456"), base: "测试", ext: "txt") == nil)
        let file = ClipFile(clip, base: "测试", ext: "md")!
        let first = model.stageFile(file)!
        let second = model.stageFile(file)!
        let bytes = try Data(contentsOf: first)
        precondition(first != second && bytes == Data(clip.text.utf8))
        precondition(first.lastPathComponent == "测试.md")
        let image = Clip(kind: .image, text: "原图", data: png, format: NSPasteboard.PasteboardType.png.rawValue)
        precondition(ClipFile(image, base: "截图", ext: "png")?.bytes == png)
        model.discardFile(first)
        precondition(!FileManager.default.fileExists(atPath: first.path))
        precondition(FileManager.default.fileExists(atPath: second.path))
        model.add(Clip(kind: .file, text: "file:///tmp/one.txt\nfile:///tmp/two.md"), keepSelection: false)
        var output: Clip?
        model.onUse = { clip, _ in output = clip }
        model.run(.filenames)
        precondition(output?.text == "one.txt\ntwo.md")
        let template = Snippet(name: "模板", body: "{{datetime}} {{weekday}} {{timestamp}} {{clipboard}}", slot: 1)
        let expanded = template.expand(now: Date(timeIntervalSince1970: 1234567890), clipboard: "{{uuid}}")!
        precondition(expanded.hasSuffix("1234567890 {{uuid}}") && expanded.contains("星期"))
        precondition(model.commitSnippets([template]))
        model.category = .snippet
        model.run(.duplicateSnippet)
        precondition(model.snippetDraft.slot == nil && model.snippetDraft.id != template.id)
        model.saveSnippet()
        precondition(model.snippets.count == 2 && model.snippets.contains(where: { $0.id == template.id }))
    }

    static func checkCapacity(_ png: Data) throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let archive = Archive(folder: folder)
        let model = PanelModel(defaults: nil)
        model.setCapacity(96)
        precondition(model.history.imageLimit == 32 * 1024 * 1024)
        let text = Clip.plain("保留文本")
        model.add(text, keepSelection: false)
        // 共享合成字节缓冲区，按不同文件名模拟总量超过旧上限的图片。
        let payload = Data(repeating: 1, count: 13 * 1024 * 1024)
        for i in 0..<4 {
            model.add(Clip(kind: .image, text: "图-\(i)", data: payload), keepSelection: false)
        }
        precondition(model.history.byteCount > 48 * 1048576)
        archive.sync(model.history.entries) { fatalError("扩容归档失败") }
        archive.finish()
        let loaded = try Archive(folder: folder).load(capacityMiB: 96)
        precondition(loaded.entries.count == 5 && loaded.capacityMiB == 96)
        model.setCapacity(999)
        precondition(model.history.capacityMiB == 96)
        model.setCapacity(48)
        precondition(model.history.entries.count == 4 && model.history.entries.last?.id == text.id)
        precondition(model.history.byteCount <= model.history.byteLimit)
        precondition(model.history.entries.allSatisfy { $0.text != "图-0" })
        precondition(model.history.byteCount == model.history.entries.reduce(0) { $0 + $1.size })
        let image = Clip(kind: .image, text: "真实合成图", data: png)
        model.add(image, keepSelection: false)
        precondition(image.thumbnail(pixels: 100) != nil)
    }

    static func checkOCRSearch() {
        let model = PanelModel(defaults: nil)
        let source = "Design Team"
        let image = Clip(kind: .image, text: "截图", source: source)
        model.add(image, keepSelection: false)
        model.query = "ysbg"
        waitForSearch(model)
        precondition(model.results.isEmpty)
        model.annotate(image.id, tags: ["方案"], text: "项目验收报告")
        waitForSearch(model)
        precondition(model.selected?.id == image.id)
        model.query = "img: yanshou fa"
        waitForSearch(model)
        precondition(model.selected?.id == image.id)
        model.annotate(image.id, text: "会议纪要")
        waitForSearch(model)
        precondition(model.results.isEmpty)
        model.query = "hyjy"
        waitForSearch(model)
        precondition(model.results.first?.id == image.id)
        model.favorite(image)
        waitForSearch(model)
        model.filters = QuickFilters(period: .today, source: source, tag: "方案", favorite: true)
        waitForSearch(model)
        precondition(model.results.first?.id == image.id)
        model.filters.period = .yesterday
        waitForSearch(model)
        precondition(model.results.isEmpty)
        model.resetBrowser()
        precondition(model.filters == QuickFilters() && model.query.isEmpty)
    }
}
