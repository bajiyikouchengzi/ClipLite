import SwiftUI
import UniformTypeIdentifiers

struct Snippet: Codable, Identifiable {
    var id = UUID()
    var name = ""
    var group = ""
    var tags = ""
    var body = ""
    var starred = false
    var modified = Date()
    var slot: Int?

    var clip: Clip {
        var entry = Clip(
            id: id, kind: .snippet, text: body,
            source: group.isEmpty ? "未分组" : group, date: modified
        )
        entry.snippetTitle = name
        entry.shortcutSlot = slot
        entry.tags = Self.parseTags(tags)
        entry.favorite = starred
        return entry
    }

    static func parseTags(_ input: String) -> [String] {
        var seen = Set<String>()
        return input.split { $0.isWhitespace || ",，#".contains($0) }
            .map { String($0.prefix(32)) }
            .filter { seen.insert($0.lowercased()).inserted }
            .prefix(12).map { $0 }
    }

    static func decode(_ data: Data) throws -> [Snippet] {
        guard data.count <= 8 * 1024 * 1024 else { throw StoreError.invalidRecord }
        let list = try JSONDecoder().decode([Snippet].self, from: data)
        let slots = list.compactMap(\.slot)
        guard slots.allSatisfy({ (1...9).contains($0) }), slots.count == Set(slots).count,
            list.count <= 1000, Set(list.map(\.id)).count == list.count,
            list.allSatisfy({ item in
                !item.name.isEmpty && !item.body.isEmpty && item.name.count <= 100
                    && item.group.count <= 60 && item.tags.count <= 400
                    && item.body.utf8.count <= 262144
            })
        else { throw StoreError.invalidRecord }
        return list
    }

    func expand(now: Date = Date(), clipboard: String?) -> String? {
        if body.contains("{{clipboard}}") && clipboard == nil { return nil }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd"
        let date = format.string(from: now)
        format.dateFormat = "HH:mm:ss"
        let time = format.string(from: now)
        format.locale = Locale(identifier: "zh_CN")
        format.dateFormat = "EEEE"
        // 剪贴板最后插入，复制进来的内容绝不再作为模板解释。
        return body.replacingOccurrences(of: "{{date}}", with: date)
            .replacingOccurrences(of: "{{time}}", with: time)
            .replacingOccurrences(of: "{{datetime}}", with: date + " " + time)
            .replacingOccurrences(of: "{{weekday}}", with: format.string(from: now))
            .replacingOccurrences(of: "{{timestamp}}", with: String(Int(now.timeIntervalSince1970)))
            .replacingOccurrences(of: "{{uuid}}", with: UUID().uuidString)
            .replacingOccurrences(of: "{{clipboard}}", with: clipboard ?? "")
    }
}

extension PanelModel {
    func resolve(_ entry: Clip) -> Clip? {
        guard entry.kind == .snippet else { return entry }
        guard let item = snippets.first(where: { $0.id == entry.id }) else { return nil }
        let slots = item.body.components(separatedBy: "{{clipboard}}").count - 1
        let clipboard = slots == 0 || paused ? nil : readTemplateClipboard?()
        guard slots * (clipboard?.utf8.count ?? 0) <= 1024 * 1024,
            let expanded = item.expand(clipboard: clipboard)
        else {
            flash("当前剪贴板不可用于模板，请检查暂停状态或内容")
            return nil
        }
        return .plain(expanded)
    }

    @discardableResult
    func commitSnippets(_ items: [Snippet]) -> Bool {
        guard !snippetsBlocked else {
            flash("片段文件异常，已保护原文件")
            return false
        }
        do {
            let sorted = items.sorted {
                if $0.starred != $1.starred { return $0.starred }
                if $0.group != $1.group { return $0.group < $1.group }
                return $0.modified > $1.modified
            }
            let data = try JSONEncoder().encode(sorted)
            _ = try Snippet.decode(data)
            if let snippetFile {
                try FileManager.default.createDirectory(
                    at: snippetFile.deletingLastPathComponent(), withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700]
                )
                try data.write(to: snippetFile, options: .atomic)
            }
            snippets = sorted
            search.prune(Set(history.entries.map(\.id)))
            refresh(keepingSelection: true)
            return true
        } catch {
            flash("片段保存失败，请检查长度、容量或目录权限")
            return false
        }
    }

    func beginSnippet(_ clip: Clip? = nil) {
        guard clip?.isTemporary != true else { return }
        notice = ""
        snippetDraft = Snippet()
        if let clip {
            snippetDraft =
                snippets.first { $0.id == clip.id }
                ?? Snippet(name: String(clip.title.prefix(36)), body: clip.text)
        }
        page = .snippet
    }

    func saveSnippet() {
        var draft = snippetDraft
        draft.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        draft.group = draft.group.trimmingCharacters(in: .whitespacesAndNewlines)
        draft.tags = Snippet.parseTags(draft.tags).joined(separator: " ")
        draft.modified = Date()
        guard !draft.name.isEmpty, !draft.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            flash("请填写标题和正文")
            return
        }
        if let slot = draft.slot, snippets.contains(where: { $0.id != draft.id && $0.slot == slot }) {
            flash("此快捷键已分配给其他片段")
            return
        }
        guard commitSnippets(snippets.filter { $0.id != draft.id } + [draft]) else { return }
        closeTools()
        category = .snippet
        query = ""
        selectedID = draft.id
        flash("片段已保存")
    }

    func annotate(_ id: UUID, tags: [String]? = nil, text: String? = nil) {
        history.annotate(id, tags: tags, recognized: text)
        if persistent { save() }
        refresh(keepingSelection: true)
    }

    func dialog(_ picker: NSSavePanel) -> URL? {
        selectingApplication = true
        defer {
            selectingApplication = false
            NSApp.windows.first { $0 is ClipboardPanel }?.makeKeyAndOrderFront(nil)
        }
        picker.level = .modalPanel
        return picker.runModal() == .OK ? picker.url : nil
    }

    func exchangeSnippets(importing: Bool) {
        let picker = importing ? NSOpenPanel() : NSSavePanel()
        picker.allowedContentTypes = [.json]
        picker.nameFieldStringValue = "ClipLite-Snippets.json"
        picker.message = importing ? "仅导入新片段，不覆盖相同 ID 的记录" : "导出为未加密 JSON，仅包含片段"
        guard let url = dialog(picker) else { return }
        do {
            if importing {
                guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                    size <= 8 * 1024 * 1024
                else { throw StoreError.invalidRecord }
                let input = try Snippet.decode(Data(contentsOf: url))
                let known = Set(snippets.map(\.id) + history.entries.map(\.id))
                // 导入不接管用户现有的快捷键；需要时再手动分配。
                let additions = input.filter { !known.contains($0.id) }.map { item in
                    var copy = item
                    copy.slot = nil
                    return copy
                }
                if commitSnippets(snippets + additions) {
                    category = .snippet
                    query = ""
                    flash("已导入 \(additions.count) 条片段")
                }
            } else {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys]
                try encoder.encode(snippets).write(to: url, options: .atomic)
                flash("片段已导出")
            }
        } catch {
            flash("读写失败，请选择 ClipLite 导出的片段文件")
        }
    }
}

struct SnippetForm: View {
    @ObservedObject var model: PanelModel
    @FocusState private var focus: Bool
    @State private var preview: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                TextField("片段标题", text: $model.snippetDraft.name)
                    .textFieldStyle(.plain)
                    .font(.system(size: 19, weight: .medium))
                    .focused($focus)
                Picker("快捷键", selection: $model.snippetDraft.slot) {
                    Text("未设置").tag(nil as Int?)
                    ForEach(1...9, id: \.self) { n in Text("⌃ \(n)").tag(Optional(n)) }
                }
                .frame(width: 150)
            }
            HStack {
                TextField("分组，如：工作", text: $model.snippetDraft.group)
                TextField("标签，用空格分隔", text: $model.snippetDraft.tags)
            }
            .textFieldStyle(.roundedBorder)
            Group {
                if let preview {
                    ScrollView {
                        Text(preview).frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    TextEditor(text: $model.snippetDraft.body)
                        .scrollContentBackground(.hidden)
                }
            }
            .font(.system(size: 14, design: .monospaced))
            .padding(8)
            .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9))
            HStack {
                Menu("插入变量") {
                    let variables = ["date", "time", "datetime", "weekday", "timestamp", "uuid", "clipboard"]
                    ForEach(variables, id: \.self) { name in
                        Button("{{\(name)}}") { model.snippetDraft.body += "{{\(name)}}" }
                    }
                }
                .disabled(preview != nil)
                Menu("追加示例") {
                    Button("每日进展") {
                        model.snippetDraft.body += "{{date}} · {{weekday}}\n已完成：\n待跟进：\n明日计划："
                    }
                    Button("问题反馈") {
                        model.snippetDraft.body += "时间：{{datetime}}\n复现步骤：\n实际结果：{{clipboard}}"
                    }
                }
                .disabled(preview != nil)
                Spacer()
                Button(preview == nil ? "预览展开结果" : "返回编辑") {
                    // 预览不读取系统剪贴板，避免在编辑器中意外展示私密文本。
                    preview = preview == nil ? model.snippetDraft.expand(clipboard: "〔当前剪贴板〕") : nil
                }
                .foregroundStyle(model.style.tint)
            }
            Divider()
            HStack {
                Text(model.notice.isEmpty ? "片段独立保存在本机，不随历史清理。" : model.notice)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("保存片段  ⌘S") { model.saveSnippet() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .font(.system(size: 12))
        .onAppear { focus = true }
    }
}
