import AppKit
import SwiftUI
import Vision

enum Theme: String, CaseIterable {
    case system = "跟随系统"
    case light = "浅色"
    case dark = "深色"

    var appearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

final class PanelModel: ObservableObject {
    // 每次模型变更由 refresh 发布列表，避免 @Published 在每次插入时复制整份历史。
    var history = History(limit: 2000, capacityMiB: 96)
    @Published private(set) var deletion: RecentDeletion?
    private var undoTimeout: DispatchWorkItem?
    private(set) var undoKeyAvailable = false
    @Published var welcome = false
    @Published private(set) var pasteTarget: PasteTarget?
    @Published private(set) var pasteRoute = PasteRoute.denied
    @Published private(set) var pasteGrant = PasteGrant.none
    var grantCheck: (Bool) -> PasteGrant = { PastePermission.current.grant(targetAllowed: $0) }
    var currentPasteTarget: () -> PasteTarget? = { PasteTarget.from(NSWorkspace.shared.frontmostApplication) }
    var accessCheck: (PasteTarget?) -> PasteRoute = { PastePermission.current.route(for: $0) }
    var accessibilityGranted: Bool { pasteRoute != .denied }
    var canPaste: Bool { autoPaste && accessibilityGranted }
    var hasWelcomePending: Bool {
        guard let defaults else { return false }
        return !defaults.bool(forKey: "welcomeSeen")
    }

    func finishWelcome() {
        welcome = false
        defaults?.set(true, forKey: "welcomeSeen")
        onFocus?()
    }

    func refreshAccess() {
        updateAccess(currentPasteTarget())
    }

    func updateAccess(_ target: PasteTarget?) {
        let route = accessCheck(target)
        if pasteTarget != target { pasteTarget = target }
        if pasteRoute != route { pasteRoute = route }
        if settings {
            let grant = grantCheck(route != .denied)
            if grant != pasteGrant { pasteGrant = grant }
        }
    }

    // 面板显示的状态只供提示；使用前再检查，显式复制不触发权限请求。
    func wantsPaste(copyOnly: Bool = false) -> Bool {
        guard autoPaste, !copyOnly else { return false }
        refreshAccess()
        return accessibilityGranted
    }

    @Published var archiveWarning = ""
    @Published var sensitiveMinutes = 5 {
        didSet { defaults?.set(sensitiveMinutes, forKey: "sensitiveMinutes") }
    }
    @Published var ignorePasswordManagers = true {
        didSet { defaults?.set(ignorePasswordManagers, forKey: "ignorePasswordManagers") }
    }
    @Published var revealedID: UUID?
    private var expiryTimer: Timer?
    @Published var skipSensitive = false {
        didSet { defaults?.set(skipSensitive, forKey: "skipSensitive") }
    }
    @Published var encryptHistory = false {
        didSet {
            defaults?.set(encryptHistory, forKey: "encryptHistory")
            if persistent { save() }
        }
    }
    func setCapacity(_ value: Int) {
        guard History.capacities.contains(value), value != history.capacityMiB else { return }
        defaults?.set(value, forKey: "historyCapacityMiB")
        discardUndo()
        history.capacityMiB = value
        history.trim()
        if persistent { save() }
        purgeCaches()
        refresh(keepingSelection: true)
    }

    @Published var historyLimit = 2000 {
        didSet {
            defaults?.set(historyLimit, forKey: "historyLimit")
            discardUndo()
            history.limit = historyLimit
            history.trim()
            if persistent { save() }
            purgeCaches()
            refresh(keepingSelection: true)
        }
    }
    @Published var snippets: [Snippet] = []
    @Published var snippetDraft = Snippet()
    @Published var tagText = ""
    @Published var tagID: UUID?
    @Published var imageOutput: Clip?
    @Published var style = ListStyleOptions() {
        didSet { defaults?.set(try? JSONEncoder().encode(style), forKey: "style") }
    }
    @Published var resumeAt: Date?
    var resumeTimer: Timer?
    var mediaToken = UUID()
    var snippetFile: URL?
    var temporaryFiles = Set<URL>()
    var readTemplateClipboard: (() -> String?)?
    var storageBlocked = false
    var snippetsBlocked = false
    @Published var cycle = false {
        didSet { defaults?.set(cycle, forKey: "cycle") }
    }
    @Published var pinned = false
    @Published var position = Position.center {
        didSet { defaults?.set(position.rawValue, forKey: "position") }
    }
    @Published private(set) var windowSize = Layout.defaultSize
    var previewWidth: CGFloat { expanded && !settings ? Layout.preview : 0 }

    @Published var retention = 0 {
        didSet {
            discardUndo()
            defaults?.set(retention, forKey: "retention")
            cleanup()
        }
    }
    @Published var ignored: [String: String] = [:] {
        didSet { defaults?.set(ignored, forKey: "ignored") }
    }
    @Published var marked: [UUID] = []
    @Published var page: ToolPage?
    var toolSourceID: UUID?
    @Published var showingFilters = false
    @Published var filters = QuickFilters() {
        didSet {
            if !resetting && filters != oldValue { refresh() }
        }
    }

    func toggleFilters() {
        showingFilters.toggle()
        if !showingFilters { filters = QuickFilters() }
    }
    @Published var draft = ""
    @Published var draftTitle = ""
    @Published var actionIndex = 0
    @Published var actionQuery = "" {
        didSet { actionIndex = 0 }
    }
    @Published var searching = false
    let search = ClipSearch()
    private var pendingSearch: DispatchWorkItem?
    private var revision = 0
    var recognition: VNRecognizeTextRequest?
    let visionQueue = DispatchQueue(label: "ClipLite.vision", qos: .userInitiated)
    private var insightID: UUID?
    private var insightRevision: Date?
    private var cachedInsight: Insight?
    var insight: Insight? {
        guard let clip = selected, !clip.isTemporary else { return nil }
        if insightID != clip.id || clip.kind == .snippet && insightRevision != clip.date {
            insightRevision = clip.date
            insightID = clip.id
            cachedInsight = Insight.detect(clip)
        }
        return cachedInsight
    }
    var selectingApplication = false
    var onDrag: (() -> Void)?
    var onPosition: (() -> Void)?

    private var resetting = false
    private(set) var highlightWords: [String] = []
    @Published var query = "" {
        didSet {
            guard query != oldValue else { return }
            undoKeyAvailable = false
            guard !resetting else { return }
            refresh(typing: true)
        }
    }
    @Published var category = Category.all {
        didSet {
            guard !resetting, category != oldValue else { return }
            notice = ""
            refresh()
        }
    }
    @Published var results: [Clip] = []
    private static let pageSize = 256
    private var filteredRows: [Clip]?
    private(set) var resultCount = 0

    func loadNextPage() {
        guard !searching, results.count < resultCount else { return }
        let range = results.count..<min(results.count + Self.pageSize, resultCount)
        if let filteredRows {
            results.append(contentsOf: filteredRows[range])
        } else {
            results.append(contentsOf: history.entries[range])
        }
    }

    @Published var selectedID: UUID? {
        didSet {
            if selectedID != oldValue && revealedID != nil { revealedID = nil }
        }
    }
    @Published var expanded = false
    @Published var settings = false
    @Published var recording = false {
        didSet {
            if !recording && recordingPlain { recordingPlain = false }
        }
    }
    @Published var recordingPlain = false
    @Published var plainShortcut: Shortcut?
    @Published var plainActive = false
    @Published var sequence: PasteSequence?
    var registerPlain: ((Shortcut?) -> Bool)?
    var registerSequence: ((Bool) -> Bool)?
    var onSequenceChange: (() -> Void)?
    @Published var notice = ""
    @Published var theme = Theme.system {
        didSet {
            defaults?.set(theme.rawValue, forKey: "theme")
            NSApp.appearance = theme.appearance
        }
    }
    @Published var shortcut = Shortcut()
    @Published var shortcutActive = false
    @Published var paused = false {
        didSet {
            if paused {
                discardUndo()
                stopSequence()
            } else {
                cancelResume()
            }
            defaults?.set(paused, forKey: "paused")
            onPause?()
        }
    }
    @Published var persistent = false {
        didSet {
            discardUndo()
            if !persistent && oldValue && !storageBlocked {
                archive.finish()
                do {
                    for clip in history.entries { try clip.payload?.retainInMemory() }
                } catch {
                    persistent = true
                    archiveWarning = "读取原件失败，已保留本地历史"
                    return
                }
            }
            defaults?.set(persistent, forKey: "persistent")
            save()
        }
    }
    @Published var autoPaste = false {
        didSet { defaults?.set(autoPaste, forKey: "autoPaste") }
    }
    let defaults: UserDefaults?
    private let archive: Archive
    private let canPersist: Bool
    private var noticeTask: DispatchWorkItem?
    var onRequestAccess: (() -> Void)?
    var onCheckUpdates: (() -> Void)?
    var onPause: (() -> Void)?
    var onResize: (() -> Void)?
    var onFocus: (() -> Void)?
    var onUse: ((Clip, Bool) -> Void)?
    var register: ((Shortcut) -> Bool)?

    init(
        defaults: UserDefaults? = .standard, archive: Archive? = nil,
        snippetFile: URL? = URL.applicationSupportDirectory.appending(path: "ClipLite/Snippets.json")
    ) {
        self.defaults = defaults
        self.archive = archive ?? Archive()
        canPersist = defaults != nil || archive != nil
        guard let defaults else { return }
        // 旧版已经有使用偏好的用户不强制重看欢迎页。
        if defaults.object(forKey: "welcomeSeen") == nil,
            ["shortcut", "autoPaste", "persistent", "historyLimit", "style", "position"].contains(where: {
                defaults.object(forKey: $0) != nil
            })
        {
            defaults.set(true, forKey: "welcomeSeen")
        }
        self.snippetFile = snippetFile
        if let snippetFile, FileManager.default.fileExists(atPath: snippetFile.path) {
            do {
                snippets = try Snippet.decode(Data(contentsOf: snippetFile))
            } catch {
                snippetsBlocked = true
                archiveWarning = "片段文件读取失败，已保护原文件"
            }
        }
        if let data = defaults.data(forKey: "style"),
            let options = try? JSONDecoder().decode(ListStyleOptions.self, from: data)
        {
            style = options
        }
        skipSensitive = defaults.bool(forKey: "skipSensitive")
        let minutes = defaults.integer(forKey: "sensitiveMinutes")
        sensitiveMinutes = [1, 5, 15, 30].contains(minutes) ? minutes : 5
        ignorePasswordManagers = defaults.object(forKey: "ignorePasswordManagers") as? Bool ?? true
        encryptHistory = defaults.bool(forKey: "encryptHistory")
        let limit = defaults.integer(forKey: "historyLimit")
        historyLimit = History.limits.contains(limit) ? limit : 2000
        let capacity = defaults.object(forKey: "historyCapacityMiB") as? Int ?? 96
        history = History(limit: historyLimit, capacityMiB: capacity)
        position = Position(rawValue: defaults.string(forKey: "position") ?? "") ?? .center
        windowSize = Self.savedWindowSize(from: defaults)
        ignored = defaults.dictionary(forKey: "ignored") as? [String: String] ?? [:]
        retention = defaults.integer(forKey: "retention")
        theme = Theme(rawValue: defaults.string(forKey: "theme") ?? "") ?? .system
        cycle = defaults.bool(forKey: "cycle")
        paused = defaults.bool(forKey: "paused")
        if paused, let deadline = defaults.object(forKey: "resumeAt") as? Date {
            if deadline > Date() {
                pauseUntil(deadline)
            } else {
                paused = false
                defaults.set(false, forKey: "paused")
                cancelResume()
            }
        }
        // 启动时只还原开关；触发 didSet 会在 load() 前用空历史删除存档。
        _persistent = Published(initialValue: defaults.bool(forKey: "persistent"))
        autoPaste = defaults.bool(forKey: "autoPaste")
        if let bytes = defaults.data(forKey: "shortcut"),
            let saved = try? JSONDecoder().decode(Shortcut.self, from: bytes)
        {
            shortcut = saved
        }
        if let bytes = defaults.data(forKey: "plainShortcut") {
            plainShortcut = try? JSONDecoder().decode(Shortcut.self, from: bytes)
        }
        if persistent {
            do {
                history = try self.archive.load(limit: historyLimit, capacityMiB: history.capacityMiB)
                if self.archive.encrypted { encryptHistory = true }
                if self.archive.needsMigration || (encryptHistory && !self.archive.encrypted) {
                    save()
                }
            } catch {
                storageBlocked = true
                archiveWarning = "历史读取失败，已停止写入，请检查钥匙串和存档"
            }
            cleanup()
            refresh()
        }
    }

    var selected: Clip? {
        results.first { $0.id == selectedID }
    }

    func resetBrowser() {
        if showingFilters { showingFilters = false }
        resetting = true
        if filters != QuickFilters() { filters = QuickFilters() }
        if !query.isEmpty { query = "" }
        if category != .all { category = .all }
        resetting = false
        refresh()
    }

    func stepCategory(_ direction: Int) {
        let categories = Category.allCases
        guard let index = categories.firstIndex(of: category) else { return }
        let offset = direction % categories.count
        category = categories[(index + offset + categories.count) % categories.count]
    }

    func refresh(keepingSelection: Bool = false, typing: Bool = false) {
        if revealedID != nil { revealedID = nil }
        checkSequence()
        revision += 1
        let token = revision
        pendingSearch?.cancel()
        pendingSearch = nil
        search.cancel()
        if !keepingSelection && !marked.isEmpty { marked.removeAll() }
        let unfiltered = category == .all && filters == QuickFilters()
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let items: HistoryRows
        if unfiltered {
            items = history.entries
        } else if category == .snippet {
            items = HistoryRows(snippets.map(\.clip))
        } else {
            items = HistoryRows(filters.apply(history.filtered(category)))
        }
        if term.isEmpty {
            highlightWords = []
            if searching { searching = false }
            apply(unfiltered ? nil : Array(items), keep: keepingSelection)
            return
        }
        // 延迟启动检索；过期回调不得覆盖较新的输入或删除操作。
        if !searching { searching = true }
        let filter = SearchFilter(term)
        let canIndex = persistent && !encryptHistory && category != .snippet && filter.literal != nil
        let delay = canIndex ? 0.008 : search.delay(
            for: filter,
            count: items.count,
            bytes: category == .snippet ? 0 : history.searchBytes
        )
        // 输入时保留上次列表和高亮；分类切换、删除等不能继续展示已无效的行。
        if !typing && !keepingSelection {
            if !results.isEmpty { results = [] }
            if selectedID != nil { selectedID = nil }
        } else if !typing {
            let ids = Set(items.map(\.id))
            results.removeAll { !ids.contains($0.id) }
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.revision == token else { return }
            self.pendingSearch = nil
            let archive = canIndex ? self.archive : nil
            self.search.find(items, query: term, archive: archive) { [weak self] matches in
                guard let self, self.revision == token else { return }
                self.highlightWords = Array(filter.words.prefix(8))
                self.searching = false
                self.apply(matches, keep: keepingSelection)
            }
        }
        pendingSearch = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func apply(_ items: [Clip]?, keep: Bool) {
        filteredRows = items
        resultCount = items?.count ?? history.entries.count
        let keepTail = results.last?.id == selectedID || results.last.map { marked.contains($0.id) } == true
        let retained = results.count + (keepTail ? 1 : 0)
        let count = min(resultCount, keep ? max(retained, Self.pageSize) : Self.pageSize)
        if let items {
            results = Array(items.prefix(count))
        } else {
            results = Array(history.entries.prefix(count))
        }
        if (!keep || selected == nil) && selectedID != results.first?.id {
            selectedID = results.first?.id
        }
        if !marked.isEmpty {
            let ids = Set(results.map(\.id))
            marked.removeAll { !ids.contains($0) }
        }
    }

    func excluded(_ bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        return ignored[bundleID] != nil || (ignorePasswordManagers && Self.passwordManagers.contains(bundleID))
    }

    private static let passwordManagers: Set<String> = [
        "com.apple.Passwords", "com.apple.keychainaccess", "com.1password.1password",
        "com.agilebits.onepassword7", "com.bitwarden.desktop", "org.keepassxc.keepassxc",
    ]

    // 仅在存在临时记录时启动一个单次定时器；休眠后按绝对时间重新校验。
    private func scheduleExpiry() {
        expiryTimer?.invalidate()
        expiryTimer = nil
        guard let deadline = history.entries.compactMap(\.sensitiveUntil).min() else { return }
        let timer = Timer(fire: deadline, interval: 0, repeats: false) { [weak self] _ in
            self?.expireSensitive()
        }
        expiryTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func expireSensitive(now: Date = Date()) {
        guard expiryTimer != nil else { return }
        let expired = Set(history.entries.compactMap { clip -> UUID? in
            guard let deadline = clip.sensitiveUntil, deadline <= now else { return nil }
            return clip.id
        })
        if !expired.isEmpty {
            _ = history.remove(ids: expired, includeFavorites: true)
            if selectedID.map(expired.contains) == true && page == .actions { closeTools() }
            refresh(keepingSelection: true)
        }
        scheduleExpiry()
    }

    func cleanup(now: Date = Date()) {
        if let expiryTimer, expiryTimer.fireDate <= now { expireSensitive(now: now) }
        guard retention > 0,
            let cutoff = Calendar.current.date(byAdding: .day, value: -retention, to: now),
            history.expire(before: cutoff)
        else { return }
        discardUndo()
        if persistent { save() }
        purgeCaches()
        refresh(keepingSelection: true)
    }

    private func purgeCaches(clearImages: Bool = true) {
        if expiryTimer != nil { scheduleExpiry() }
        search.prune(Set(history.entries.map(\.id)))
        if clearImages { Clip.clearThumbnails() }
        insightID = nil
        cachedInsight = nil
    }

    func diskUsage() async -> (database: Int, snippets: Int) {
        guard defaults != nil else { return (0, 0) }
        return await archive.diskUsage(snippets: snippetFile)
    }

    func releaseCaches() {
        Clip.clearThumbnails()
        search.releaseIndexes()
        cachedInsight = nil
        insightID = nil
    }

    func save() {
        guard canPersist, !storageBlocked else { return }
        archive.sync(persistent ? history.entries : HistoryRows(), encrypt: encryptHistory, failure: saveFailed)
    }

    private func saveFailed() {
        archiveWarning = "历史保存失败，请检查钥匙串或目录权限"
        flash(archiveWarning)
    }

    func finish() {
        for url in temporaryFiles { discardFile(url) }
        expiryTimer?.invalidate()
        archive.finish()
    }

    func add(_ item: Clip, keepSelection: Bool) {
        let previousCount = history.entries.count
        var captured = item
        if item.possiblySensitive {
            guard !skipSensitive else { return }
            captured.sensitiveUntil = Date().addingTimeInterval(Double(sensitiveMinutes * 60))
        }
        guard captured.size <= history.byteLimit else {
            flash("内容超出历史容量，请在存储设置中扩容")
            return
        }
        let removed = history.add(captured)
        if captured.isTemporary || (expiryTimer != nil && history.entries.count <= previousCount) {
            scheduleExpiry()
        }
        if !removed.isEmpty { search.discard(removed) }
        if persistent && canPersist && !storageBlocked {
            let incoming = history.entries.first.map { $0.id == captured.id ? [$0] : [] } ?? []
            archive.append(incoming, removing: removed, encrypt: encryptHistory, failure: saveFailed)
        }
        // 新的复制内容不会改变片段，避免打断片段的搜索或编辑。
        if category != .snippet {
            refresh(keepingSelection: keepSelection)
        } else {
            checkSequence()
        }
    }

    func favorite(_ clip: Clip) {
        guard !clip.isTemporary, !searching else { return }
        if clip.kind == .snippet {
            var list = snippets
            if let i = list.firstIndex(where: { $0.id == clip.id }) {
                list[i].starred.toggle()
                commitSnippets(list)
            }
            return
        }
        history.toggleFavorite(clip.id)
        if persistent { save() }
        refresh(keepingSelection: true)
    }

    func remove(_ clip: Clip, allowUndo: Bool = true) {
        if clip.kind == .snippet {
            snippetDraft = snippets.first { $0.id == clip.id } ?? Snippet()
            page = .deleteSnippet
            return
        }
        guard let position = history.entries.firstIndex(where: { $0.id == clip.id }) else { return }
        discardUndo()
        let original = history.entries[position]
        if persistent && allowUndo && original.payload != nil {
            // 删除事务提交后仍需支持五秒撤销。
            archive.finish()
            do {
                try original.payload?.retainInMemory()
            } catch {
                flash("原件读取失败，未删除记录")
                return
            }
        }
        let nextID = history.entries.indices.contains(position + 1) ? history.entries[position + 1].id : nil
        let replacingSelection = selectedID == clip.id
        let index = results.firstIndex { $0.id == clip.id } ?? 0
        history.remove(clip.id)
        if persistent { save() }
        refresh(keepingSelection: true)
        if replacingSelection {
            selectedID = results.indices.contains(index) ? results[index].id : results.last?.id
        }
        purgeCaches(clearImages: false)
        // 仅短暂保留最近一次删除；显式永久删除和识别为敏感的文本不留撤销副本。
        guard allowUndo, !original.isTemporary, !original.possiblySensitive else {
            flash("已永久删除")
            return
        }
        notice = ""
        deletion = RecentDeletion(clip: original, nextID: nextID, expires: Date().addingTimeInterval(5))
        undoKeyAvailable = query.isEmpty
        let task = DispatchWorkItem { [weak self] in self?.discardUndo() }
        undoTimeout = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: task)
    }

    private func discardUndo() {
        undoTimeout?.cancel()
        undoTimeout = nil
        deletion = nil
        undoKeyAvailable = false
    }

    func undoDeletion(now: Date = Date()) {
        guard let deleted = deletion else { return }
        discardUndo()
        guard now < deleted.expires, history.restore(deleted) else {
            flash("撤销已过期、记录已存在或容量不足")
            return
        }
        if persistent { save() }
        refresh(keepingSelection: true)
        if results.contains(where: { $0.id == deleted.clip.id }) { selectedID = deleted.clip.id }
        flash("已恢复记录")
    }

    func clear(ids: Set<UUID>? = nil, includeFavorites: Bool = false) {
        discardUndo()
        stopSequence()
        let targets = ids ?? Set(history.entries.map(\.id))
        let removed = history.remove(ids: targets, includeFavorites: includeFavorites)
        purgeCaches()
        closeTools()
        if persistent { save() }
        refresh()
        flash("已清理 \(removed) 条历史")
    }

    func move(_ delta: Int) {
        guard !searching, !results.isEmpty else { return }
        let index = results.firstIndex { $0.id == selectedID } ?? 0
        if index + delta >= results.count { loadNextPage() }
        let next = results[min(max(index + delta, 0), results.count - 1)].id
        if selectedID != next { selectedID = next }
    }

    func use(_ clip: Clip, copyOnly: Bool = false) {
        guard !searching else { return }
        if let deadline = clip.sensitiveUntil {
            guard deadline > Date(), history.entries.contains(where: { $0.id == clip.id }) else {
                expireSensitive()
                return
            }
        }
        if results.contains(where: { $0.id == clip.id }) { selectedID = clip.id }
        marked.removeAll()
        guard let output = resolve(clip) else { return }
        onUse?(output, wantsPaste(copyOnly: copyOnly))
    }

    static func savedWindowSize(from defaults: UserDefaults) -> NSSize {
        // 兼容旧版宽高键；单个字段缺失时仅回退对应的维度。
        let width = defaults.object(forKey: "width") as? Double ?? Layout.width
        let height = defaults.object(forKey: "height") as? Double ?? Layout.height
        return Layout.boundedSize(NSSize(width: width, height: height))
    }

    func setWindowSize(_ proposed: NSSize, apply: Bool = true) {
        let size = Layout.boundedSize(proposed)
        guard size != windowSize else { return }
        windowSize = size
        defaults?.set(Double(size.width), forKey: "width")
        defaults?.set(Double(size.height), forKey: "height")
        if apply { onResize?() }
    }

    func resetWindowSize() {
        setWindowSize(Layout.defaultSize)
    }

    func togglePreview() {
        revealedID = nil
        expanded.toggle()
        defaults?.set(expanded, forKey: "previewExpanded")
        onResize?()
        onFocus?()
    }

    func showSettings(_ value: Bool) {
        revealedID = nil
        recording = false
        settings = value
        if !value { onPosition?() }
        notice = ""
        onResize?()
        if !value { onFocus?() }
    }

    func setShortcut(_ value: Shortcut) {
        recording = false
        guard value != shortcut || !shortcutActive else { return }
        guard !value.isSystemPaste, !value.matches(.next), plainShortcut?.matches(value) != true else {
            flash("请避开 ⌘V、顺序粘贴键和纯文本快捷键")
            return
        }
        guard register?(value) == true else {
            flash("快捷键已被占用，请尝试其他组合")
            return
        }
        shortcut = value
        shortcutActive = true
        defaults?.set(try? JSONEncoder().encode(value), forKey: "shortcut")
    }

    func flash(_ message: String) {
        noticeTask?.cancel()
        notice = message
        let task = DispatchWorkItem { [weak self] in self?.notice = "" }
        noticeTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: task)
    }
}
