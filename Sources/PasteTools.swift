import AppKit
import SwiftUI

struct PasteSequence {
    private(set) var ids: [UUID]
    private(set) var sourceID: UUID?
    private var parts: [UUID: Clip] = [:]
    private(set) var index = 0
    var current: UUID { ids[index] }
    var progress: String { "\(index + 1)/\(ids.count)" }

    init?(_ clips: [Clip]) {
        guard clips.count >= 2, clips.allSatisfy({ !$0.isTemporary && ($0.kind == .text || $0.kind == .link) })
        else {
            return nil
        }
        // 只保存标识，既不复制正文，也不让已删除的内容留在队列中。
        ids = clips.map(\.id)
    }

    init?(source: Clip, parts: [String]) {
        guard !source.isTemporary, source.kind == .text || source.kind == .link,
            (2...200).contains(parts.count)
        else { return nil }
        // 拆分结果只跟随当前队列，不插入历史，也不修改原文。重复字段使用独立 ID。
        sourceID = source.id
        let clips = parts.map(Clip.plain)
        ids = clips.map(\.id)
        self.parts = Dictionary(uniqueKeysWithValues: clips.map { ($0.id, $0) })
    }

    func part(_ id: UUID) -> Clip? { parts[id] }

    func isValid(in history: History) -> Bool {
        if let sourceID { return history.entries.contains { $0.id == sourceID && !$0.isTemporary } }
        let available = Set(history.entries.map(\.id))
        return ids.allSatisfy(available.contains)
    }

    mutating func select(_ position: Int) {
        if ids.indices.contains(position) { index = position }
    }

    mutating func move(_ position: Int, by delta: Int) {
        guard ids.indices.contains(position), ids.indices.contains(position + delta) else { return }
        ids.swapAt(position, position + delta)
    }

    mutating func remove(_ position: Int) {
        guard ids.count > 1, ids.indices.contains(position) else { return }
        let removed = ids.remove(at: position)
        parts.removeValue(forKey: removed)
        if position < index || index == ids.count { index -= 1 }
    }

    mutating func moveNext() -> Bool {
        guard index + 1 < ids.count else { return false }
        index += 1
        return true
    }
}

extension PanelModel {
    func setPlainShortcut(_ value: Shortcut?) {
        recording = false
        if let value, value.matches(shortcut) || value.isSystemPaste || value.matches(.next) {
            flash("请避开呼出快捷键、⌘V 和顺序粘贴键")
            return
        }
        guard registerPlain?(value) == true else {
            flash("快捷键已被占用，请重新录制")
            return
        }
        plainShortcut = value
        plainActive = value != nil
        if let value {
            defaults?.set(try? JSONEncoder().encode(value), forKey: "plainShortcut")
        } else {
            defaults?.removeObject(forKey: "plainShortcut")
        }
    }

    func startSequence(_ prepared: PasteSequence? = nil) {
        guard !paused else {
            flash("请先恢复记录，再使用顺序粘贴")
            return
        }
        guard accessibilityGranted else {
            flash("请先在设置 → 通用中授权粘贴")
            return
        }
        guard let queue = prepared ?? PasteSequence(selectedItems),
            prepared != nil || queue.ids.count == marked.count,
            queue.isValid(in: history)
        else {
            flash("请按顺序选择至少两条文本或链接")
            return
        }
        guard !shortcut.matches(.next), plainShortcut?.matches(.next) != true,
            registerSequence?(true) == true
        else {
            flash("⌃⌥ V 已被占用，请检查快捷键设置")
            return
        }
        if page == .split { closeTools() }
        sequence = queue
        marked.removeAll()
        onSequenceChange?()
    }

    func advanceSequence(after id: UUID) {
        guard var queue = sequence, queue.current == id else { return }
        guard queue.moveNext(), queue.isValid(in: history) else {
            stopSequence()
            return
        }
        sequence = queue
        onSequenceChange?()
    }

    func checkSequence() {
        if let id = toolSourceID, !history.entries.contains(where: { $0.id == id }) {
            closeTools()
            flash("来源记录已移除")
        }
        if let queue = sequence, !queue.isValid(in: history) {
            stopSequence()
        }
    }

    func stopSequence() {
        guard sequence != nil else { return }
        sequence = nil
        if page == .queue { closeTools() }
        _ = registerSequence?(false)
        onSequenceChange?()
    }
}

extension AppDelegate {
    func configurePasteTools() {
        plainHotkey.action = { [weak self] in self?.directPaste(sequential: false) }
        nextHotkey.action = { [weak self] in self?.directPaste(sequential: true) }
        model.registerPlain = { [weak self] shortcut in
            guard let self else { return false }
            guard let shortcut else {
                self.plainHotkey.unregister()
                return true
            }
            return self.plainHotkey.register(shortcut)
        }
        if let shortcut = model.plainShortcut, !shortcut.matches(.next), !shortcut.matches(model.shortcut) {
            model.plainActive = plainHotkey.register(shortcut)
        }
        model.registerSequence = { [weak self] enabled in
            guard let self else { return false }
            if enabled { return self.nextHotkey.register(.next) }
            self.nextHotkey.unregister()
            return true
        }
        model.onSequenceChange = { [weak self] in
            guard let self else { return }
            self.sequenceTimeout?.invalidate()
            self.sequenceTimeout = nil
            let button = self.status.button
            guard let queue = self.model.sequence else {
                button?.title = ""
                button?.imagePosition = .imageOnly
                button?.toolTip = "ClipLite"
                return
            }
            if self.model.page != .queue { self.panel.orderOut(nil) }
            button?.imagePosition = .imageLeading
            button?.title = " " + queue.progress + "  ⌃⌥V"
            button?.toolTip = "⌃⌥ V 顺序粘贴 · " + queue.progress
            // 只在队列存续期间注册下一条快捷键，闲置三分钟自动释放。
            self.sequenceTimeout = Timer.scheduledTimer(withTimeInterval: 180, repeats: false) {
                [weak self] _ in self?.model.stopSequence()
            }
        }
    }

    @objc func cancelSequence() {
        model.stopSequence()
    }

    func directPaste(sequential: Bool) {
        guard !panel.isKeyWindow, !model.recording, !model.selectingApplication, !pastePending,
            model.page != .editor, model.page != .snippet,
            let target = NSWorkspace.shared.frontmostApplication,
            target.processIdentifier != ProcessInfo.processInfo.processIdentifier
        else { return }
        model.updateAccess(PasteTarget.from(target))
        guard model.accessibilityGranted else {
            model.stopSequence()
            show(settings: true)
            model.flash("请先为目标应用授权粘贴，剪贴板未更改")
            return
        }
        // 避免用户快速复制后立即粘贴，覆盖尚未被常规轮询采集的上一条内容。
        poll()
        let count = board.changeCount
        let clip: Clip
        if sequential {
            guard let queue = model.sequence, queue.isValid(in: model.history),
                let next = queue.part(queue.current) ?? model.history.entries.first(where: { $0.id == queue.current })
            else {
                model.stopSequence()
                return
            }
            clip = next
        } else {
            guard model.plainActive, !model.paused, !model.excluded(target.bundleIdentifier),
                let current = Clip.plainText(from: board),
                !model.skipSensitive || !current.possiblySensitive
            else {
                NSSound.beep()
                return
            }
            clip = current
        }

        // 等按键释放再核对前台进程、授权和剪贴板，避免切换窗口时误粘或跳过队列项。
        pastePending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            guard let self else { return }
            guard !self.panel.isKeyWindow, !self.model.paused,
                self.pasteRoute(to: target) != .denied else {
                self.pastePending = false
                return
            }
            self.commitPaste(clip, sequential: sequential, expectedCount: count) { done in
                let written = self.changeCount
                self.postPaste(to: target, expectedCount: written, valid: {
                    !self.panel.isKeyWindow && !self.model.paused &&
                        (sequential ? self.model.sequence?.current == clip.id : self.model.plainActive)
                }) { sent in
                    done(sent)
                    if !sent && self.board.changeCount == written &&
                        NSWorkspace.shared.frontmostApplication?.processIdentifier == target.processIdentifier {
                        self.showPasteFallback()
                    }
                }
            }
        }
    }

    func commitPaste(
        _ clip: Clip, sequential: Bool, expectedCount: Int, send: (@escaping (Bool) -> Void) -> Void
    ) {
        guard board.changeCount == expectedCount,
            sequential ? model.sequence?.current == clip.id : model.plainActive,
            clip.put(on: board)
        else {
            pastePending = false
            return
        }
        changeCount = board.changeCount
        send { [weak self] sent in
            self?.pastePending = false
            if sent && sequential { self?.model.advanceSequence(after: clip.id) }
        }
    }

    private func pasteRoute(to target: NSRunningApplication) -> PasteRoute {
        guard !target.isTerminated, target.processIdentifier != ProcessInfo.processInfo.processIdentifier,
            NSWorkspace.shared.frontmostApplication?.processIdentifier == target.processIdentifier
        else { return .denied }
        return model.accessCheck(PasteTarget.from(target))
    }

    func postPaste(
        to target: NSRunningApplication, expectedCount: Int,
        valid: @escaping () -> Bool, completion: @escaping (Bool) -> Void
    ) {
        guard valid(), board.changeCount == expectedCount else { return completion(false) }
        switch pasteRoute(to: target) {
        case .denied: completion(false)
        case .keyboard: completion(sendCommandV(to: target))
        case .menu:
            // 只在实际粘贴时后台查找菜单。准备期间切换窗口、撤销授权或改写剪贴板均取消。
            let pid = target.processIdentifier
            DispatchQueue.global(qos: .userInitiated).async {
                let item = PasteMenu.find(pid: pid)
                DispatchQueue.main.async {
                    guard let item, valid(), self.board.changeCount == expectedCount,
                        self.pasteRoute(to: target) == .menu else { return completion(false) }
                    // 不重试未确认的点击，避免粘贴两次。
                    completion(PasteMenu.press(item, pid: pid))
                }
            }
        }
    }

    func showPasteFallback() {
        let hint = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 290, height: 44),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        hint.level = .floating
        hint.ignoresMouseEvents = true
        hint.isReleasedWhenClosed = false
        hint.contentView = NSHostingView(rootView: Text("已复制，请在目标应用按 ⌘V 粘贴").padding())
        hint.center()
        hint.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { hint.close() }
    }

    private func sendCommandV(to target: NSRunningApplication) -> Bool {
        guard
            let source = CGEventSource(stateID: .combinedSessionState),
            let down = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: true),
            let up = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: false)
        else { return false }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.postToPid(target.processIdentifier)
        up.postToPid(target.processIdentifier)
        return true
    }
}
