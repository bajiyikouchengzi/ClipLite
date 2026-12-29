import SwiftUI

extension HistoryRow {
    var titleText: AttributedString {
        let title = String(clip.title.prefix(256))
        var text = AttributedString(title)
        guard !model.query.isEmpty else { return text }
        for word in model.highlightWords {
            var range = title.startIndex..<title.endIndex
            while let hit = title.range(of: word, options: .caseInsensitive, range: range),
                hit.upperBound > range.lowerBound,
                let start = AttributedString.Index(hit.lowerBound, within: text),
                let end = AttributedString.Index(hit.upperBound, within: text)
            {
                text[start..<end].backgroundColor = model.style.tint.opacity(0.24)
                range = hit.upperBound..<title.endIndex
            }
        }
        return text
    }

    func dragItem() -> NSItemProvider {
        guard !clip.isTemporary, !model.searching else { return NSItemProvider() }
        if clip.kind == .image, let bytes = clip.data {
            let provider = NSItemProvider()
            provider.registerDataRepresentation(
                forTypeIdentifier: clip.format ?? "public.png", visibility: .all
            ) { finish in
                finish(bytes, nil)
                return nil
            }
            return provider
        }
        if clip.kind == .file, let url = clip.files.first {
            return NSItemProvider(object: url as NSURL)
        }
        // 拖动模板只传递原文，避免隐式读取当前剪贴板。
        return NSItemProvider(object: clip.text as NSString)
    }
}

struct CodePreview: View {
    let content: String
    let json: Bool
    @State private var colored: AttributedString?

    var body: some View {
        Text(colored ?? AttributedString(content))
            .task(id: content) {
                let value = content
                let isJSON = json
                let result = await Task.detached(priority: .utility) {
                    Self.highlight(value, json: isJSON)
                }.value
                if !Task.isCancelled { colored = result }
            }
    }

    nonisolated static func highlight(_ content: String, json: Bool) -> AttributedString {
        let pattern =
            json
            ? #""(?:\\.|[^"\\])*"|\b(?:true|false|null)\b|-?[0-9]+(?:\.[0-9]+)?"#
            : #"(?i)\b(?:select|from|where|as|and|or|by|order|group|update|insert|set|join|values|limit|into|on|delete)\b|'(?:''|[^'])*'"#
        var value = AttributedString(content)
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return value }
        let range = NSRange(content.startIndex..., in: content)
        for match in regex.matches(in: content, range: range).prefix(400) {
            guard let r = Range(match.range, in: content),
                let a = AttributedString.Index(r.lowerBound, within: value),
                let b = AttributedString.Index(r.upperBound, within: value)
            else { continue }
            let token = content[r]
            let key = r.upperBound < content.endIndex && content[r.upperBound] == ":"
            let string = token.first == "\"" || token.first == "'"
            value[a..<b].foregroundColor = key ? Color.blue : string ? Color.teal : Color.purple
        }
        return value
    }
}

extension PanelModel {
    func finishTags() {
        if let tagID { annotate(tagID, tags: Snippet.parseTags(tagText)) }
        closeTools()
        flash("标签已更新")
    }

    func finishDeleteSnippet() {
        if commitSnippets(snippets.filter { $0.id != snippetDraft.id }) {
            closeTools()
            flash("片段已删除")
        }
    }

    func pauseUntil(_ date: Date) {
        paused = true
        resumeAt = date
        defaults?.set(date, forKey: "resumeAt")
        resumeTimer?.invalidate()
        let timer = Timer(fire: date, interval: 0, repeats: false) { [weak self] _ in
            self?.paused = false
        }
        resumeTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func cancelResume() {
        resumeTimer?.invalidate()
        resumeTimer = nil
        resumeAt = nil
        defaults?.removeObject(forKey: "resumeAt")
    }
}
