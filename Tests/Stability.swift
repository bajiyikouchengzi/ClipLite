import SwiftUI

final class ComposingEditor: NSTextView {
    override func hasMarkedText() -> Bool { true }
}

extension Smoke {
    static func checkStability() throws {
        try checkLightweightFeatures()
        var history = History(limit: 2000)
        for n in 1...10000 {
            let clip = Clip(kind: n % 5 == 0 ? .link : .text, text: "编号 \(n) 设计评审")
            history.add(clip)
            if n.isMultiple(of: 7) { history.toggleFavorite(clip.id) }
            if n.isMultiple(of: 11) { history.add(clip) }
            if n.isMultiple(of: 23) { history.annotate(clip.id, recognized: "文字") }
            if n.isMultiple(of: 31) { history.remove(clip.id) }
            if n.isMultiple(of: 100) {
                precondition(history.entries.count <= history.limit)
                precondition(history.byteCount == history.entries.reduce(0) { $0 + $1.size })
                precondition(history.searchBytes == history.entries.reduce(0) { $0 + $1.searchBytes })
            }
        }
        let model = PanelModel(defaults: nil)
        model.history = history
        model.refresh()
        let preserved = model.selected!
        model.remove(model.results[10])
        precondition(model.selectedID == preserved.id)
        for _ in 0..<100 {
            for section in Category.allCases {
                precondition(model.category == section)
                precondition(model.selectedID == model.results.first?.id)
                model.move(3)
                model.stepCategory(1)
            }
        }
        for i in 0..<150 {
            model.query = "序号\(i)"
            if i.isMultiple(of: 30) { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
            model.stepCategory(1)
        }
        model.category = .text
        model.query = "编号 9999"
        waitForSearch(model)
        precondition(model.selected?.text == "编号 9999 设计评审")
        model.resetBrowser()
        precondition(model.category == .all && model.query.isEmpty)
        model.category = .snippet
        model.beginSnippet()
        model.snippetDraft = Snippet(name: "测试", body: "稳定性")
        model.saveSnippet()
        model.query = "稳定性"
        waitForSearch(model)
        let snippetID = model.selectedID
        model.add(.plain("其他应用新复制的内容"), keepSelection: false)
        precondition(!model.searching && model.selectedID == snippetID && snippetID != nil)
        print("稳定性：10,000 次插入、700 次分类切换、150 次交错搜索通过")

        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = Archive(folder: folder)
        var batch = History(limit: 100)
        for i in 0..<180 {
            batch.add(.plain("archive \(i)"))
            store.sync(batch.entries) { fatalError("归档写入失败") }
        }
        store.finish()
        let restored = try Archive(folder: folder).load()
        precondition(restored.entries.map(\.id) == batch.entries.map(\.id))
        print("归档：180 次连续异步写入和重新加载通过")
        try checkIndicators()
    }

    static func checkIndicators() throws {
        let model = PanelModel(defaults: nil)
        model.theme = .light
        model.shortcutActive = true
        let repeated = String(repeating: "内容预览 · 滚动测试\n", count: 80)
        let samples = [
            "梳理下周产品评审议程", "周末徒步路线与集合时间", "同步本周项目进度", "核对设计稿与开发排期",
            "明天下午三点，设计评审", "整理用户反馈和访谈笔记", "夜间模式的配色方案",
            "检查搜索框的中文输入体验", "周五前确认下个版本的范围", "打包并检查安装文件",
            "ClipLite 1.0 · 发布清单", "归档本周会议记录",
        ]
        let bundles = ["com.apple.Notes", "com.apple.MobileSMS", "com.apple.TextEdit"]
        for i in (0..<48).reversed() {
            let text = i < samples.count ? samples[i] : "设计记录 \(i)\n" + repeated
            model.add(
                Clip(
                    kind: .text, text: text, source: "本地示例", bundle: bundles[i % 3],
                    date: Date().addingTimeInterval(Double(-i * 120))),
                keepSelection: false
            )
        }
        model.category = .text
        let window = NSPanel(
            contentRect: NSRect(x: -10000, y: -10000, width: Layout.width, height: Layout.height),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        let host = PanelHost(rootView: PanelContent(model: model))
        host.sizingOptions = []
        window.contentView = host
        window.isOpaque = false
        window.backgroundColor = .clear
        window.setFrameOrigin(NSPoint(x: -10000, y: -10000))
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }

        func scrolls(_ view: NSView) -> [NSScrollView] {
            if let scroll = view as? NSScrollView { return [scroll] }
            return view.subviews.flatMap(scrolls)
        }
        func settle(_ seconds: Double = 0.2) {
            RunLoop.current.run(until: Date().addingTimeInterval(seconds))
        }
        func verify(_ count: Int) -> [(NSScrollView, SlimScroller)] {
            settle()
            let views = scrolls(host)
            precondition(views.count == count, "滚动区域数不符：\(views.count)")
            return views.map { scroll in
                let bars = scroll.subviews.compactMap { $0 as? SlimScroller }
                precondition(!scroll.hasVerticalScroller && bars.count == 1)
                precondition(abs(scroll.contentView.bounds.width - scroll.bounds.width) < 1)
                precondition(abs(bars[0].bounds.height - scroll.bounds.height) < 1)
                return (scroll, bars[0])
            }
        }
        let (scroll, bar) = verify(1)[0]
        precondition(bar.knob.width == 3)
        model.move(10)
        settle()
        precondition(scroll.documentVisibleRect.minY > 0 && bar.visible)
        let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let path = output.appending(path: "scroll.png")
        try bitmap.representation(using: .png, properties: [:])!.write(to: path)
        settle(1.1)
        precondition(!bar.visible && bar.alphaValue < 0.05)

        func mouse(_ type: NSEvent.EventType, y: CGFloat) -> NSEvent {
            NSEvent.mouseEvent(
                with: type, location: bar.convert(NSPoint(x: 5, y: y), to: nil),
                modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1
            )!
        }
        let location = bar.convert(NSPoint(x: 5, y: bar.knob.midY), to: host.superview)
        precondition(host.hitTest(location) === bar, "滚动滑块不可点击")
        bar.mouseDown(with: mouse(.leftMouseDown, y: bar.knob.midY))
        precondition(bar.knob.width == 5)
        bar.mouseDragged(with: mouse(.leftMouseDragged, y: bar.bounds.height))
        bar.mouseUp(with: mouse(.leftMouseUp, y: bar.bounds.height))
        settle()
        precondition(scroll.documentVisibleRect.minY > 1000)
        model.stepCategory(-1)
        let list = verify(1)[0].0
        precondition(list.documentVisibleRect.minY == 0 && model.selectedID == model.results.first?.id)
        model.move(17)
        model.expanded = true
        window.setContentSize(NSSize(width: 916, height: 466))
        let both = verify(2)
        precondition(both.allSatisfy { !$0.1.knob.isEmpty })
        model.showActions()
        _ = verify(1)
        model.closeTools()
        model.edit(repeated, title: "编辑")
        _ = verify(1)
        model.closeTools()
        model.beginSnippet()
        model.snippetDraft.body = repeated
        _ = verify(1)
        model.closeTools()
        model.expanded = false
        model.clear()
        model.add(.plain("短内容"), keepSelection: false)
        precondition(verify(1)[0].1.knob.isEmpty)
        print("界面：列表、预览、快捷操作和两个编辑器的滚动条宽度、滚动、隐藏、拖动及分类回顶检查通过")
    }
}

extension Smoke {
    static func checkLightweightFeatures() throws {
        let model = PanelModel(defaults: nil)
        defer { model.finish() }
        let normal = Clip.plain("剪贴板检索")
        model.add(normal, keepSelection: false)
        let phonetic = SearchFilter("jtb")
        let search = model.search
        let cold = search.delay(for: phonetic, count: 500, bytes: 100)
        precondition(search.delay(for: SearchFilter("中文"), count: 500, bytes: 100) < cold)
        precondition(search.delay(for: phonetic, count: 2000, bytes: 100) > cold)
        precondition(search.delay(for: phonetic, count: 10, bytes: 3_000_000) == 0.045)
        model.query = "不存在"
        model.query = "jtb"
        precondition(model.results.first?.id == normal.id && model.searching)
        waitForSearch(model)
        precondition(model.selectedID == normal.id && search.delay(for: phonetic, count: 500, bytes: 100) < cold)
        model.releaseCaches()
        precondition(search.delay(for: phonetic, count: 500, bytes: 100) == cold)
        model.query = ""

        // 使用独立计时器和命名剪贴板，验证切换档位不消耗下一条变更。
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let app = AppDelegate(model: model, board: board)
        defer { app.timer?.invalidate() }
        app.changeCount = board.changeCount
        app.updatePolling(now: 10)
        precondition(app.timer?.timeInterval == 0.5)
        let baseline = app.timer
        app.updatePolling(now: 11, copied: true)
        let burst = app.timer
        precondition(baseline?.isValid == false && burst?.timeInterval == 0.025)
        app.updatePolling(now: 13, copied: true)
        app.updatePolling(now: 15)
        precondition(app.timer === burst)
        app.updatePolling(now: 16)
        precondition(app.timer?.timeInterval == 0.5 && board.changeCount == app.changeCount)
        app.timer?.invalidate()

        precondition(model.excluded("com.apple.Passwords"))
        model.ignorePasswordManagers = false
        precondition(!model.excluded("com.apple.Passwords"))
        let secret = Clip.plain("验证码：123456")
        model.skipSensitive = true
        model.add(secret, keepSelection: false)
        precondition(model.history.entries.count == 1)
        model.skipSensitive = false
        model.sensitiveMinutes = 1
        model.add(secret, keepSelection: false)
        let temp = model.selected!
        precondition(temp.isTemporary && !temp.title.contains("123456") && model.insight == nil)
        precondition(!model.commands.contains(.saveSnippet) && !model.commands.contains(.edit))
        model.run(.edit)
        model.run(.saveSnippet)
        model.favorite(temp)
        model.mark(temp)
        precondition(model.page == nil && !model.selected!.favorite && model.marked.isEmpty)
        let row = HistoryRow(model: model, clip: temp, index: 0)
        precondition(row.dragItem().registeredTypeIdentifiers.isEmpty)
        model.query = "123456"
        waitForSearch(model)
        precondition(model.results.isEmpty)
        model.query = ""
        var output: Clip?
        model.onUse = { clip, _ in output = clip }
        model.use(temp)
        precondition(output?.text == secret.text)
        output = nil

        // 用临时数据库实读验证：开启持久化也不能将临时正文写入归档。
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let archive = Archive(folder: folder)
        archive.sync(model.history.entries) { fatalError("测试归档写入失败") }
        archive.finish()
        let restored = try Archive(folder: folder).load()
        precondition(restored.entries.map(\.id) == [normal.id])

        model.revealedID = temp.id
        model.selectedID = normal.id
        precondition(model.revealedID == nil)
        model.sensitiveMinutes = 5
        model.add(.plain("password: secret-test"), keepSelection: false)
        model.expireSensitive(now: Date().addingTimeInterval(61))
        precondition(model.history.entries.count == 2 && model.results.allSatisfy { $0.id != temp.id })
        model.use(temp)
        precondition(output == nil)
        model.expireSensitive(now: Date().addingTimeInterval(301))
        precondition(model.history.entries.map(\.id) == [normal.id] && model.deletion == nil)

        let image = Clip(kind: .image, text: "png", data: Data(repeating: 42, count: 4096))
        model.add(image, keepSelection: false)
        let totals = StorageUsage.breakdown(model.history)
        precondition(totals[.image] == image.size && totals[.text] == normal.size)
        precondition(model.history.searchBytes == normal.size + 3)
        precondition(totals.values.reduce(0, +) == model.history.byteCount)
        print("轻量模式：自适应搜索、动态轮询、遮罩与到期、临时归档隔离和容量统计通过")
    }
}
