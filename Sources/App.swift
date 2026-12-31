import AppKit
import Sparkle
import SwiftUI

final class ClipboardPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func animationResizeTime(_ newFrame: NSRect) -> TimeInterval { 0.15 }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    let model: PanelModel
    let hotkey = GlobalHotkey()
    let plainHotkey = GlobalHotkey(id: 2, onRelease: true)
    let nextHotkey = GlobalHotkey(id: 3, onRelease: true)
    var sequenceTimeout: Timer?
    var pastePending = false
    let board: NSPasteboard
    var panel: ClipboardPanel!
    var status: NSStatusItem!
    var timer: Timer?
    private var burstUntil: TimeInterval = 0
    private var previewRelease: DispatchWorkItem?
    private var pressure: DispatchSourceMemoryPressure?
    var monitor: Any?
    var cleanupTimer: Timer?
    private var accessGuide: AccessibilityGuide?
    var anchor: NSPoint?
    var liveResizeStart: NSSize?
    // 只在用户请求时初始化，常驻监听不发起更新请求。
    private lazy var updates = SPUStandardUpdaterController(
        startingUpdater: true,
        updaterDelegate: nil,
        userDriverDelegate: nil
    )
    private var lastSource: String?
    private var returningFromPaste = false
    private var cycling = false
    var previousApp: NSRunningApplication?
    var changeCount = 0

    init(model: PanelModel = PanelModel(), board: NSPasteboard = .general) {
        self.model = model
        self.board = board
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = model.theme.appearance
        configurePanel()
        configureMenu()
        model.onRequestAccess = { [weak self] in self?.showAccessGuide() }
        model.onCheckUpdates = { [weak self] in self?.checkForUpdates() }
        hotkey.action = { [weak self] in self?.activateShortcut() }
        model.register = { [weak self] shortcut in self?.hotkey.register(shortcut) ?? false }
        model.shortcutActive = hotkey.register(model.shortcut)
        configurePasteTools()
        model.onResize = { [weak self] in self?.resize(animated: true) }
        model.onPosition = { [weak self] in self?.anchorWindow() }
        model.onDrag = { [weak self] in self?.didDrag() }
        model.onFocus = { [weak self] in self?.focus() }
        model.onPause = { [weak self] in self?.restartMonitoring() }
        model.onUse = { [weak self] clip, paste in self?.use(clip, paste: paste) }
        model.readTemplateClipboard = { [weak self] in
            guard let self, !self.model.paused else { return nil }
            let front = NSWorkspace.shared.frontmostApplication
            guard !self.model.excluded(front?.bundleIdentifier),
                let clip = Clip.read(from: self.board, app: front), clip.editable,
                !clip.possiblySensitive
            else { return nil }
            return clip.text
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged, .leftMouseDown]) {
            [weak self] event in
            self?.handle(event) == true ? nil : event
        }
        restartMonitoring()
        let events = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        events.setEventHandler { [weak self] in self?.model.releaseCaches() }
        events.activate()
        pressure = events
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(wokeFromSleep),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(sourceChanged(_:)),
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil
        )
        cleanupTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            self?.model.cleanup()
        }
        cleanupTimer?.tolerance = 120
        // 登录启动时安静驻留菜单栏，不抢走输入焦点。
        let login =
            NSAppleEventManager.shared().currentAppleEvent?
            .paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        if !login { show(settings: !model.shortcutActive) }
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
        pressure?.cancel()
        previewRelease?.cancel()
        accessGuide?.close()
        cleanupTimer?.invalidate()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        if let monitor { NSEvent.removeMonitor(monitor) }
        model.stopSequence()
        model.finish()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !panel.isVisible { show() }
        return true
    }

    func configurePanel() {
        panel = ClipboardPanel(
            contentRect: NSRect(x: 0, y: 0, width: Layout.width, height: Layout.height),
            styleMask: [.borderless, .nonactivatingPanel, .resizable],
            backing: .buffered,
            defer: false
        )
        panel.title = "ClipLite"
        // 快捷面板反复显示和隐藏时避免系统窗口动画占用后台工作线程。
        panel.animationBehavior = .none
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.delegate = self
        let view = PanelHost(rootView: PanelContent(model: model))
        view.sizingOptions = []
        panel.contentView = view
    }

    private func configureMenu() {
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        status.button?.toolTip = "ClipLite"
        let menu = NSMenu()
        menu.delegate = self
        status.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let label = model.shortcutActive ? "打开 ClipLite    \(model.shortcut.label)" : "打开 ClipLite"
        menu.addItem(withTitle: label, action: #selector(openPanel), keyEquivalent: "").target = self
        if let queue = model.sequence {
            menu.addItem(withTitle: "管理粘贴队列…", action: #selector(openQueue), keyEquivalent: "").target = self
            menu.addItem(
                withTitle: "结束顺序粘贴（⌃⌥ V · \(queue.progress)）",
                action: #selector(cancelSequence), keyEquivalent: ""
            ).target = self
        }
        for minutes in [5, 30, 60] {
            let entry = menu.addItem(
                withTitle: "暂停 \(minutes) 分钟", action: #selector(pauseFor(_:)), keyEquivalent: "")
            entry.target = self
            entry.tag = minutes
        }
        if let date = model.resumeAt {
            menu.addItem(
                withTitle: "恢复时间  " + date.formatted(date: .omitted, time: .shortened),
                action: nil, keyEquivalent: "")
        }
        let pause = model.paused ? "恢复记录" : "暂停记录"
        menu.addItem(withTitle: pause, action: #selector(togglePause), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "设置…", action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.addItem(
            withTitle: "检查更新…", action: #selector(checkForUpdates), keyEquivalent: ""
        ).target = self
        menu.addItem(withTitle: "退出 ClipLite", action: #selector(NSApp.terminate(_:)), keyEquivalent: "q")
    }

    private func showAccessGuide() {
        model.refreshAccess()
        let permission = PastePermission.current
        // 系统设置成为前台后仍需检查最初的目标，而不是系统设置本身。
        let target = model.pasteTarget
        guard PastePermission.openSettings() else {
            model.flash("请在系统设置中打开「\(permission.pane)」")
            return
        }
        let fallback = panel.screen
        model.recording = false
        panel.orderOut(nil)
        accessGuide?.close()
        let guide = AccessibilityGuide(permission: permission, target: target, grantCheck: model.grantCheck) { [weak model] in
            guard let model else { return false }
            return model.accessCheck(target) != .denied
        }
        accessGuide = guide
        guide.onDismiss = { [weak self] in
            self?.accessGuide = nil
            self?.model.updateAccess(target)
        }

        // 等系统设置完成切换；用户已返回 ClipLite 时不再弹出。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self, weak guide] in
            guard let guide, self?.accessGuide === guide else { return }
            let frame = AccessibilityGuide.settingsFrame()
            let screen = frame.flatMap { rect in
                NSScreen.screens.first { $0.frame.contains(NSPoint(x: rect.midX, y: rect.midY)) }
            }
            guard let bounds = (screen ?? fallback ?? NSScreen.main)?.visibleFrame else {
                guide.close()
                return
            }
            guide.present(on: bounds, beside: frame)
        }
    }

    @objc func checkForUpdates() {
        // 浮动面板会遮住更新提示；编辑中的草稿先交给用户保存。
        if model.page == .editor || model.page == .snippet {
            panel.makeKeyAndOrderFront(nil)
            model.flash("请先保存或关闭编辑器，再检查更新")
            return
        }
        model.recording = false
        panel.orderOut(nil)
        NSApp.activate()
        if updates.updater.canCheckForUpdates {
            updates.checkForUpdates(nil)
        }
    }

    @objc func pauseFor(_ sender: NSMenuItem) {
        model.pauseUntil(Date(timeIntervalSinceNow: Double(sender.tag * 60)))
    }

    @objc func openPanel() { show() }
    @objc func openSettings() { show(settings: true) }

    @objc func openQueue() {
        guard model.page != .editor, model.page != .snippet else { return }
        show()
        model.run(.queue)
    }
    @objc func togglePause() { model.paused.toggle() }

    @objc private func wokeFromSleep() {
        model.expireSensitive()
        updatePolling()
    }

    private func restartMonitoring() {
        burstUntil = 0
        timer?.invalidate()
        timer = nil
        status.button?.image = model.paused ? PaperIcon.paused : PaperIcon.active
        guard !model.paused else { return }
        // 只记录启动或恢复后新复制的内容，跳过暂停期间的剪贴板。
        changeCount = board.changeCount
        lastSource = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        updatePolling()
    }

    // 检测到复制后短暂提高采样率；只在切换档位时更换定时器，不重置 changeCount。
    func updatePolling(now: TimeInterval = ProcessInfo.processInfo.systemUptime, copied: Bool = false) {
        guard !model.paused else { return }
        if copied { burstUntil = now + 3 }
        let fast = now < burstUntil
        let interval = fast ? 0.025 : 0.5
        guard timer?.timeInterval != interval else { return }
        timer?.invalidate()
        let ticker = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            self?.poll()
        }
        ticker.tolerance = fast ? 0.003 : 0.08
        RunLoop.main.add(ticker, forMode: .common)
        timer = ticker
    }

    @objc private func sourceChanged(_ notification: Notification) {
        let source = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        // 快速切换应用时，丢弃被忽略应用尚未轮询到的变更。
        if !model.paused && (model.excluded(lastSource) || model.excluded(source?.bundleIdentifier)) {
            changeCount = board.changeCount
        }
        lastSource = source?.bundleIdentifier
        if panel.isVisible && model.pinned { model.updateAccess(PasteTarget.from(source)) }
    }

    func poll() {
        guard !model.paused else { return }
        let count = board.changeCount
        guard changeCount != count else {
            if timer?.timeInterval == 0.025 { updatePolling() }
            return
        }
        changeCount = count
        let app = NSWorkspace.shared.frontmostApplication
        guard !model.excluded(app?.bundleIdentifier) else { return }
        if let item = Clip.read(from: board, app: app, imageLimit: model.history.imageLimit),
            changeCount == board.changeCount
        {
            if timer != nil { updatePolling(copied: true) }
            model.add(item, keepSelection: panel.isVisible && !model.results.isEmpty)
        }
    }

    func activateShortcut() {
        guard !model.selectingApplication, !model.recording else { return }
        guard model.cycle, !model.welcome, !model.hasWelcomePending,
            !model.settings || !panel.isVisible, model.page == nil
        else {
            toggle()
            return
        }
        if !panel.isVisible {
            show()
        } else if !model.results.isEmpty {
            if model.selectedID == model.results.last?.id && model.results.count == model.resultCount {
                model.selectedID = model.results.first?.id
            } else {
                model.move(1)
            }
        }
        cycling = true
    }

    func toggle() {
        guard !model.selectingApplication else { return }
        if panel.isVisible {
            if model.page != nil { model.closeTools() }
            panel.orderOut(nil)
        } else {
            show()
        }
    }

    func show(settings: Bool = false) {
        previewRelease?.cancel()
        previewRelease = nil
        accessGuide?.close()
        model.welcome = !settings && model.hasWelcomePending
        previousApp = NSWorkspace.shared.frontmostApplication
        model.updateAccess(PasteTarget.from(previousApp))
        anchorWindow()
        if model.page != nil { model.closeTools() }
        model.cleanup()
        model.resetBrowser()
        poll()
        model.notice = ""
        model.expanded = model.style.remember && model.defaults?.bool(forKey: "previewExpanded") == true
        model.recording = false
        model.settings = settings
        resize(animated: false)
        panel.makeKeyAndOrderFront(nil)
        if !settings && !model.welcome {
            focus()
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .restoreSelection, object: nil)
            }
        }
        if !model.archiveWarning.isEmpty { model.flash(model.archiveWarning) }
    }

    func focus() {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .focusSearch, object: nil)
        }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        model.refreshAccess()
    }

    func windowDidResignKey(_ notification: Notification) {
        model.revealedID = nil
        cycling = false
        guard !model.selectingApplication, !returningFromPaste else { return }
        // 切换应用查资料时保留编辑草稿，避免失焦即丢失未保存的输入。
        if model.page == .editor || model.page == .snippet { return }
        if !model.pinned {
            if model.page != nil { model.closeTools() }
            panel.orderOut(nil)
        }
        model.recording = false
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        if !panel.isVisible {
            model.revealedID = nil
            previewRelease?.cancel()
            let task = DispatchWorkItem { [weak self] in
                guard self?.panel.isVisible == false else { return }
                Clip.clearPreviews()
            }
            previewRelease = task
            DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: task)
        }
        // 隐藏时不为上一次查询继续构建索引。
        if !panel.isVisible && !returningFromPaste && (!model.query.isEmpty || model.category != .all) {
            model.resetBrowser()
        }
    }

    func use(_ clip: Clip, paste: Bool) {
        guard !returningFromPaste, !pastePending else { return }
        guard clip.put(on: board) else {
            model.flash("复制失败，请重试")
            return
        }
        changeCount = board.changeCount
        guard paste else {
            if model.pinned {
                model.flash("已复制")
            } else {
                panel.orderOut(nil)
            }
            return
        }
        let front = NSWorkspace.shared.frontmostApplication
        guard let target = model.pinned ? front : previousApp,
            target.processIdentifier == front?.processIdentifier,
            target.processIdentifier != ProcessInfo.processInfo.processIdentifier
        else {
            model.flash("已复制，请切回目标应用按 ⌘V")
            return
        }
        model.updateAccess(PasteTarget.from(target))
        guard model.accessibilityGranted else {
            model.flash("已复制，请按 ⌘V 或在设置中授权目标应用")
            return
        }
        pastePending = true
        returningFromPaste = model.pinned
        let pinned = model.pinned
        panel.orderOut(nil)
        if pinned { panel.orderFront(nil) }
        // 固定时仅交还键盘焦点。粘贴前再次核对前台应用和剪贴板版本。
        let count = changeCount
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            guard let self else { return }
            self.postPaste(to: target, expectedCount: count, valid: {
                !self.panel.isKeyWindow && self.panel.isVisible == pinned
            }) { [self] sent in
                self.returningFromPaste = false
                self.pastePending = false
                guard sent else {
                    if self.board.changeCount == count && !self.panel.isKeyWindow &&
                        NSWorkspace.shared.frontmostApplication?.processIdentifier == target.processIdentifier {
                        self.model.flash("已复制，目标应用未能自动粘贴，请按 ⌘V")
                        if !pinned { self.showPasteFallback() }
                    }
                    return
                }
                guard pinned else { return }
                // 等待目标应用消费粘贴事件；期间若用户切换应用，不再抢回焦点。
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                    guard let self, self.model.pinned, self.panel.isVisible,
                        !self.returningFromPaste, self.board.changeCount == count,
                        NSWorkspace.shared.frontmostApplication?.processIdentifier == target.processIdentifier
                    else { return }
                    self.panel.makeKey()
                }
            }
        }
    }

    func handle(_ event: NSEvent) -> Bool {
        guard panel.isKeyWindow, !model.selectingApplication else { return false }
        if event.type == .flagsChanged {
            // 仅在预览已经打开后新按下 Option 时显示，避免呼出快捷键顺带揭示正文。
            if !event.modifierFlags.contains(.option) {
                if model.revealedID != nil { model.revealedID = nil }
            } else if [58, 61].contains(event.keyCode), model.expanded, !model.searching,
                model.page == nil, !model.settings, model.selected?.isTemporary == true
            {
                model.revealedID = model.selectedID
            }
            if cycling && event.modifierFlags.intersection(model.shortcut.flags).isEmpty {
                cycling = false
                if let selected = model.selected { model.use(selected) }
            }
            return false
        }
        cycling = false
        guard event.type == .keyDown else { return false }
        return handlePanelKey(event)
    }

    func handleToolKey(_ event: NSEvent, flags: NSEvent.ModifierFlags, key: String) -> Bool {
        if event.keyCode == 53 || (flags == .command && key == "k" && model.page == .actions) {
            model.closeTools()
            return true
        }
        if model.page == .recognizing || model.page == .processing { return true }
        if flags.isEmpty && event.keyCode == 36 {
            if model.page == .tags {
                model.finishTags()
                return true
            }
            if model.page == .image {
                model.copyOutput()
                return true
            }
        }
        if flags == .command && model.page == .snippet && key == "s" {
            model.saveSnippet()
            return true
        }
        if flags == .command {
            if model.page == .editor && (event.keyCode == 36 || key == "s") {
                model.completeEdit(save: key == "s")
                return true
            }
            let actions = [
                "a": #selector(NSText.selectAll(_:)),
                "v": #selector(NSText.paste(_:)),
                "c": #selector(NSText.copy(_:)),
                "x": #selector(NSText.cut(_:)),
                "z": Selector(("undo:")),
            ]
            if let selector = actions[key] {
                return NSApp.sendAction(selector, to: nil, from: nil)
            }
        }
        guard model.page == .actions, flags.isEmpty else { return false }
        let commands = model.commands
        switch event.keyCode {
        case 125: model.actionIndex = min(model.actionIndex + 1, max(0, commands.count - 1))
        case 126: model.actionIndex = max(0, model.actionIndex - 1)
        case 36, 76:
            if commands.indices.contains(model.actionIndex) {
                model.run(commands[model.actionIndex])
            }
        default: return false
        }
        return true
    }

    func handlePanelKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if model.recording {
            if event.keyCode == 53 {
                model.recording = false
            } else if let shortcut = Shortcut(event: event) {
                if model.recordingPlain {
                    model.setPlainShortcut(shortcut)
                } else {
                    model.setShortcut(shortcut)
                }
            } else {
                model.flash("使用 ⌘、⌥ 或 ⌃ 搭配字母或数字")
            }
            return true
        }
        // 中文输入法正在选词时，把方向键、回车和空格留给输入法。
        if let editor = panel.firstResponder as? NSTextView, editor.hasMarkedText() {
            return false
        }
        if flags == .command && key == "0" {
            model.resetWindowSize()
            return true
        }
        if model.welcome {
            guard flags.isEmpty, [36, 53, 76].contains(event.keyCode) else { return false }
            model.finishWelcome()
            return true
        }
        if model.page != nil {
            return handleToolKey(event, flags: flags, key: key)
        }
        if event.keyCode == 53 {
            if model.settings {
                model.showSettings(false)
            } else if !model.marked.isEmpty {
                model.marked.removeAll()
            } else if model.sequence != nil {
                model.stopSequence()
                model.flash("已结束顺序粘贴")
            } else if !model.query.isEmpty {
                model.query = ""
            } else if model.showingFilters {
                model.toggleFilters()
            } else {
                panel.orderOut(nil)
            }
            return true
        }
        if flags == .command && key == "," {
            model.showSettings(true)
            return true
        }
        guard !model.settings else { return false }
        if flags == .command && key == "f" && model.category != .snippet {
            model.toggleFilters()
            return true
        }
        // 沿用上一帧列表时，仍允许继续输入、编辑搜索词和切换分类，禁止误用旧行。
        if model.searching {
            if flags.isEmpty && [36, 76, 125, 126].contains(event.keyCode) { return true }
            if flags == .command {
                if key == "c" {
                    if let editor = panel.firstResponder as? NSTextView, editor.selectedRange().length > 0 {
                        editor.copy(nil)
                    }
                    return true
                }
                if [36, 51, 76].contains(event.keyCode) || ["k", "e", "j", "d"].contains(key) || Int(key) != nil {
                    return true
                }
            }
            if flags == [.command, .shift] && key == "j" { return true }
        }
        if flags == [.command, .shift], key == "j" {
            model.startSequence()
            return true
        }
        if flags == .command, key == "z", model.undoKeyAvailable, model.query.isEmpty,
            model.category != .snippet
        {
            model.undoDeletion()
            return true
        }
        // 输入期间保留左右移动、选区与系统修饰键；⌘[ / ⌘] 可带着关键词切换。
        if flags.isEmpty && model.query.isEmpty && (event.keyCode == 123 || event.keyCode == 124) {
            model.stepCategory(event.keyCode == 123 ? -1 : 1)
            return true
        }
        if flags == .command && (key == "[" || key == "]") {
            model.stepCategory(key == "[" ? -1 : 1)
            return true
        }
        if flags == .control, let slot = Int(key), let item = model.snippets.first(where: { $0.slot == slot }) {
            model.use(item.clip)
            return true
        }
        if flags == .command {
            if event.keyCode == 36 || event.keyCode == 76 {
                if model.marked.isEmpty { model.run(.plain) } else { model.useSelection() }
                return true
            }
            switch key {
            case "n":
                model.beginSnippet()
                return true
            case "k":
                model.showActions()
                return true
            case "p":
                model.run(.pin)
                return true
            case "e":
                model.run(.edit)
                return true
            case "j":
                model.run(.mark)
                return true
            default: break
            }
            if let number = Int(key), number > 0, model.results.indices.contains(number - 1) {
                model.use(model.results[number - 1])
                return true
            }
            if key == "a" || key == "v" || key == "x" || key == "z" {
                let selectors = [
                    "a": #selector(NSText.selectAll(_:)),
                    "v": #selector(NSText.paste(_:)),
                    "x": #selector(NSText.cut(_:)),
                    "z": Selector(("undo:")),
                ]
                if let action = selectors[key] {
                    return NSApp.sendAction(action, to: nil, from: nil)
                }
            }
            guard let clip = model.selected else { return false }
            switch event.keyCode {
            case 8:
                if model.marked.isEmpty, let editor = panel.firstResponder as? NSTextView,
                    editor.selectedRange().length > 0
                {
                    editor.copy(nil)
                } else {
                    model.useSelection(copyOnly: true)
                }
            case 2: model.favorite(clip)
            case 51:
                if !event.isARepeat { model.remove(clip) }
            default: return false
            }
            return true
        }
        if event.keyCode == 49 && (flags == .option || (flags.isEmpty && model.query.isEmpty)) {
            if !event.isARepeat { model.togglePreview() }
            return true
        }
        guard flags.isEmpty else { return false }
        switch event.keyCode {
        case 125: model.move(1)
        case 126: model.move(-1)
        case 36, 76:
            model.useSelection()
        default: return false
        }
        return true
    }
}

#if !TESTING
@main
enum ClipLite {
    static func main() {
        let app = NSApplication.shared
        // 避免并行运行不同版本时同时写入同一份历史。
        if let identifier = Bundle.main.bundleIdentifier,
            NSRunningApplication.runningApplications(withBundleIdentifier: identifier).contains(where: {
                $0.processIdentifier != ProcessInfo.processInfo.processIdentifier && !$0.isTerminated
            })
        {
            let alert = NSAlert()
            alert.messageText = "ClipLite 已在运行"
            alert.informativeText = "请先从菜单栏退出旧版，再打开此版本。"
            alert.runModal()
            return
        }
        let delegate = AppDelegate()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
#endif
