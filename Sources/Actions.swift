import AppKit
import Vision

enum Position: String, CaseIterable {
    case center = "屏幕居中"
    case cursor = "鼠标附近"
    case last = "上次位置"
}

enum ToolPage {
    case actions, editor, recognizing, processing, image, snippet, deleteSnippet, tags
    case split, queue, exportFile
}

enum Command: Hashable {
    case transform(Transformation)
    case media(MediaTask)
    case copy
    case edit
    case favorite
    case pin
    case ocr
    case mark
    case merge
    case convert
    case remove
    case settings
    case resetSize
    case preview
    case newSnippet
    case saveSnippet
    case importSnippets
    case exportSnippets
    case tags
    case plain
    case finder
    case path
    case clearMarks
    case startSequence
    case stopSequence
    case cleanLink
    case split, queue, exportFile, filenames, duplicateSnippet

    var title: String {
        switch self {
        case .transform(let tool): return tool.rawValue
        case .media(let task): return task.rawValue
        case .split: return "拆分并顺序粘贴"
        case .queue: return "管理粘贴队列"
        case .exportFile: return "生成文件 · 另存、复制或拖出"
        case .filenames: return "复制文件名"
        case .duplicateSnippet: return "复制片段为新模板"
        case .copy: return "复制"
        case .edit: return "编辑内容"
        case .favorite: return "切换收藏"
        case .pin: return "切换固定窗口"
        case .ocr: return "识别图片文字 · OCR"
        case .mark: return "切换多选标记"
        case .merge: return "合并所选内容"
        case .convert: return "内容转换"
        case .remove: return "删除记录"
        case .resetSize: return "恢复默认窗口大小"
        case .settings: return "偏好设置"
        case .preview: return "切换预览"
        case .newSnippet: return "新建片段"
        case .saveSnippet: return "存为常用片段"
        case .importSnippets: return "导入片段"
        case .exportSnippets: return "导出片段"
        case .tags: return "设置标签"
        case .plain: return "使用纯文本"
        case .finder: return "在访达中显示"
        case .path: return "复制文件路径"
        case .clearMarks: return "取消全部选择"
        case .startSequence: return "顺序粘贴 · 用 ⌃⌥ V 逐条粘贴"
        case .stopSequence: return "结束顺序粘贴"
        case .cleanLink: return "净化链接 · 移除跟踪参数"
        }
    }

    var icon: String {
        switch self {
        case .transform: return "textformat"
        case .media(.qr), .media(.scan): return "qrcode"
        case .media: return "photo"
        case .newSnippet, .saveSnippet: return "text.badge.plus"
        case .importSnippets: return "square.and.arrow.down"
        case .exportSnippets: return "square.and.arrow.up"
        case .tags: return "tag"
        case .plain: return "text.alignleft"
        case .finder, .path, .filenames: return "folder"
        case .split: return "scissors"
        case .queue: return "list.number"
        case .exportFile: return "doc.badge.plus"
        case .duplicateSnippet: return "doc.on.doc"
        case .clearMarks: return "xmark.circle"
        case .startSequence: return "list.number"
        case .stopSequence: return "stop.circle"
        case .cleanLink: return "link"
        case .copy: return "doc.on.doc"
        case .edit: return "pencil"
        case .favorite: return "star"
        case .pin: return "pin"
        case .ocr: return "text.viewfinder"
        case .mark: return "checkmark.circle"
        case .merge: return "text.append"
        case .convert: return "wand.and.stars"
        case .remove: return "trash"
        case .resetSize: return "arrow.counterclockwise"
        case .settings: return "slider.horizontal.3"
        case .preview: return "sidebar.right"
        }
    }

    var shortcut: String? {
        switch self {
        case .startSequence: return "⌘⇧ J"
        case .newSnippet: return "⌘ N"
        case .plain: return "⌘ ↩"
        case .copy: return "⌘ C"
        case .edit: return "⌘ E"
        case .favorite: return "⌘ D"
        case .pin: return "⌘ P"
        case .mark: return "⌘ J"
        case .merge: return "↩"
        case .remove: return "⌘ ⌫"
        case .resetSize: return "⌘ 0"
        case .settings: return "⌘ ,"
        case .preview: return "⌥ 空格"
        default: return nil
        }
    }
}

extension PanelModel {
    func label(for command: Command) -> String {
        switch command {
        case .edit where selected?.kind == .snippet: return "编辑片段"
        case .remove where selected?.kind == .snippet: return "删除片段"
        case .convert: return insight?.action ?? command.title
        case .pin: return pinned ? "取消固定窗口" : "固定窗口 · 连续操作"
        case .favorite: return selected?.favorite == true ? "取消收藏" : "添加收藏"
        case .merge: return "合并\(canPaste ? "粘贴" : "复制") · \(marked.count) 条"
        case .mark: return marked.contains(where: { $0 == selectedID }) ? "取消选择" : "加入多选"
        default: return command.title
        }
    }

    var commands: [Command] {
        var items: [Command] = sequence == nil ? [] : [.queue, .stopSequence]
        if !marked.isEmpty {
            if selectedItems.first?.kind == .image {
                if marked.count > 1 { items.append(.media(.join)) }
            } else {
                if canStartSequence { items.append(.startSequence) }
                items.append(.merge)
                if marked.count == 2 { items.append(.transform(.diff)) }
            }
            items.append(.clearMarks)
        }
        if let clip = selected, clip.isTemporary {
            items += [.copy, .preview]
        } else if let clip = selected {
            items.append(.copy)
            if clip.kind == .text || clip.kind == .link {
                items += [.split, .exportFile]
            }
            if clip.kind == .image { items.append(.exportFile) }
            if clip.kind == .snippet { items.append(.duplicateSnippet) }
            if clip.kind == .link { items.append(.cleanLink) }
            if clip.editable { items += [.edit, .mark, .plain] }
            if clip.kind == .image {
                items += [.ocr, .media(.scan), .mark, .media(.png), .media(.jpeg), .media(.shrink)]
            }
            if clip.kind == .file { items += [.finder, .path, .filenames] }
            if insight != nil { items.append(.convert) }
            if clip.editable && clip.kind != .snippet { items.append(.saveSnippet) }
            if clip.kind != .snippet { items.append(.tags) }
            items += [.favorite, .preview]
            if clip.editable && clip.textBytes <= 2000 { items.append(.media(.qr)) }
        }
        items += [.pin, .settings, .resetSize, .newSnippet]
        if category == .snippet { items += [.importSnippets, .exportSnippets] }
        if let selected, selected.editable, !selected.isTemporary {
            items += Transformation.allCases.filter { $0 != .diff }.map(Command.transform)
        }
        if selected != nil { items.append(.remove) }
        if actionQuery.isEmpty { return items }
        return items.filter { label(for: $0).localizedCaseInsensitiveContains(actionQuery) }
    }

    func showActions() {
        guard !searching else { return }
        revealedID = nil
        actionQuery = ""
        page = .actions
    }

    func closeTools() {
        mediaToken = UUID()
        imageOutput = nil
        snippetDraft = Snippet()
        toolSourceID = nil
        tagID = nil
        tagText = ""
        recognition?.cancel()
        recognition = nil
        page = nil
        draft = ""
        draftTitle = ""
        actionQuery = ""
        onFocus?()
    }

    func run(_ command: Command) {
        guard !searching else { return }
        if selected?.isTemporary == true {
            // 快捷键也走同一份限制，避免绕过右键菜单把正文带入编辑器或常用片段。
            switch command {
            case .copy, .preview, .remove, .pin, .settings, .resetSize, .newSnippet,
                .startSequence, .stopSequence, .queue, .clearMarks, .merge:
                break
            default: return
            }
        }
        if page != nil { closeTools() }
        switch command {
        case .newSnippet: beginSnippet()
        case .importSnippets: exchangeSnippets(importing: true)
        case .exportSnippets: exchangeSnippets(importing: false)
        case .startSequence: startSequence()
        case .stopSequence: stopSequence()
        case .queue:
            if sequence != nil { page = .queue }
        case .clearMarks: marked.removeAll()
        case .pin:
            pinned.toggle()
        case .resetSize: resetWindowSize()
        case .settings:
            showSettings(true)
        case .preview:
            togglePreview()
        case .merge:
            useSelection()
        default:
            guard let clip = selected else { return }
            switch command {
            case .split, .exportFile:
                guard !clip.isTemporary, clip.kind != .snippet, clip.kind != .file else { return }
                notice = ""
                toolSourceID = clip.id
                page = command == .split ? .split : .exportFile
            case .filenames:
                guard clip.kind == .file else { return }
                onUse?(.plain(clip.files.map(\.lastPathComponent).joined(separator: "\n")), false)
            case .duplicateSnippet:
                beginSnippet(clip)
                snippetDraft.id = UUID()
                snippetDraft.name = String(snippetDraft.name.prefix(95)) + " 副本"
                snippetDraft.slot = nil
            case .cleanLink:
                guard clip.kind == .link, let clean = LinkCleaner.clean(clip.text) else {
                    flash("没有可安全移除的跟踪参数")
                    return
                }
                edit(clean, title: "净化链接")
            case .saveSnippet: beginSnippet(clip)
            case .tags:
                tagID = clip.id
                tagText = (clip.tags ?? []).joined(separator: " ")
                page = .tags
            case .media(let task): performMedia(task, clip: clip)
            case .transform(let tool): transform(tool, clip: clip)
            case .finder: NSWorkspace.shared.activateFileViewerSelecting(clip.files)
            case .path: onUse?(.plain(clip.files.map(\.path).joined(separator: "\n")), false)
            case .plain:
                if clip.editable, let output = resolve(clip) {
                    onUse?(.plain(output.text), wantsPaste())
                }
            case .copy: use(clip, copyOnly: true)
            case .favorite: favorite(clip)
            case .mark: mark(clip)
            case .remove: remove(clip)
            case .edit:
                if clip.kind == .snippet {
                    beginSnippet(clip)
                    return
                }
                guard clip.editable else {
                    flash("可编辑文本和链接，图片请先识别文字")
                    return
                }
                edit(clip.text, title: "编辑内容")
            case .ocr: recognize(clip)
            case .convert:
                guard let insight else { return }
                if case .link(let url) = insight {
                    NSWorkspace.shared.open(url)
                } else {
                    onUse?(.plain(insight.value), false)
                }
            default: break
            }
        }
    }

    func transform(_ tool: Transformation, clip: Clip) {
        let pair = selectedItems
        let first = tool == .diff ? pair.first?.text ?? "" : clip.text
        let other = tool == .diff ? pair.last?.text : nil
        let token = UUID()
        mediaToken = token
        draftTitle = tool.rawValue
        page = .processing
        visionQueue.async { [weak self] in
            let output = tool.apply(first, other: other)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.mediaToken == token else { return }
                if let output, output.utf8.count <= 1024 * 1024 {
                    self.edit(output, title: tool.rawValue)
                } else {
                    self.closeTools()
                    self.flash("格式不匹配或内容过长，请检查输入")
                }
            }
        }
    }

    var canStartSequence: Bool {
        guard marked.count > 1, let first = marked.first,
            let clip = results.first(where: { $0.id == first })
        else { return false }
        return clip.kind == .text || clip.kind == .link
    }

    var selectedItems: [Clip] {
        guard !marked.isEmpty else { return [] }
        let byID = Dictionary(uniqueKeysWithValues: results.map { ($0.id, $0) })
        return marked.compactMap { byID[$0] }
    }

    func mark(_ clip: Clip) {
        guard !clip.isTemporary, !searching else { return }
        guard clip.editable || clip.kind == .image else {
            flash("请选择文本、链接或图片")
            return
        }
        if let first = selectedItems.first, (first.kind == .image) != (clip.kind == .image) {
            flash("图片和文本请分别选择")
            return
        }
        if clip.kind == .image && marked.count >= 8 && !marked.contains(clip.id) {
            flash("一次最多拼接 8 张图片")
            return
        }
        selectedID = clip.id
        if let index = marked.firstIndex(of: clip.id) {
            marked.remove(at: index)
        } else {
            marked.append(clip.id)
        }
    }

    func useSelection(copyOnly: Bool = false) {
        guard !searching else { return }
        if marked.isEmpty {
            if let selected { use(selected, copyOnly: copyOnly) }
            return
        }
        // 保留用户点选顺序，合并为一次写入，避免逐条模拟粘贴造成乱序。
        let items = selectedItems
        if let first = items.first, first.kind == .image {
            if items.count == 1 {
                use(first, copyOnly: copyOnly)
            } else {
                performMedia(.join, clip: first)
            }
            return
        }
        var parts: [String] = []
        var total = 0
        for item in items {
            guard let resolved = resolve(item) else { return }
            total += resolved.text.utf8.count
            guard total <= 8 * 1024 * 1024 else {
                flash("合并结果超过 8 MB，请减少选择")
                return
            }
            parts.append(resolved.text)
        }
        guard parts.count == marked.count else {
            flash("所选内容已变化，请重新选择")
            marked.removeAll()
            return
        }
        let merged = parts.joined(separator: "\n")
        marked.removeAll()
        onUse?(.plain(merged), wantsPaste(copyOnly: copyOnly))
    }

    func edit(_ text: String, title: String) {
        draft = text
        draftTitle = title
        page = .editor
    }

    func completeEdit(save: Bool) {
        guard !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            draft.utf8.count <= 1024 * 1024
        else {
            flash("请输入非空文本，大小不超过 1 MB")
            return
        }
        let item = Clip.plain(draft)
        if save && skipSensitive && item.possiblySensitive {
            flash("已开启过滤，未保存敏感文本")
            return
        }
        closeTools()
        marked.removeAll()
        if save {
            resetBrowser()
            add(item, keepSelection: false)
            flash(item.possiblySensitive ? "敏感文本仅临时保留" : "已另存为新记录")
        } else {
            onUse?(item, wantsPaste())
        }
    }

    func recognize(_ clip: Clip) {
        guard let data = clip.data else { return }
        let request = VNRecognizeTextRequest()
        recognition = request
        page = .recognizing
        visionQueue.async { [weak self] in
            let output = try? TextRecognition.recognize(data, request: request)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.recognition === request else { return }
                self.recognition = nil
                guard let output, !output.isEmpty else {
                    self.closeTools()
                    self.flash(output == nil ? "识别失败，请检查图片" : "图片中没有找到文字")
                    return
                }
                // OCR 是用户主动请求的操作；疑似敏感结果只在编辑器展示，不附加到图片存档。
                if output.utf8.count <= 262144 && !Clip.plain(output).possiblySensitive {
                    self.annotate(clip.id, text: output)
                }
                self.edit(output, title: "识别结果 · OCR")
            }
        }
    }
}
