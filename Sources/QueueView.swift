import SwiftUI

enum SplitMode: String, CaseIterable {
    case automatic = "自动"
    case newline = "换行"
    case tab = "Tab"
    case comma = "逗号"
    case custom = "自定义"

    func parts(_ input: String, custom: String) -> [String]? {
        guard input.utf8.count <= 262144 else { return nil }
        let text = input.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let separator: String
        switch self {
        case .automatic:
            if text.contains("\t") {
                separator = "\t"
            } else if text.contains("\n") {
                separator = "\n"
            } else {
                separator = ","
            }
        case .newline: separator = "\n"
        case .tab: separator = "\t"
        case .comma: separator = ","
        case .custom: separator = custom
        }
        guard !separator.isEmpty, separator.utf8.count <= 64 else { return nil }

        // 限制切分次数，连续分隔符不生成空项。自动模式按行处理表格。
        let normalized = separator == "," && self != .custom
            ? text.replacingOccurrences(of: "，", with: ",") : text
        let content = self == .automatic && separator == "\t"
            ? normalized.replacingOccurrences(of: "\n", with: "\t") : normalized
        let fields = content.split(separator: separator, maxSplits: 200, omittingEmptySubsequences: true)
        guard fields.count <= 200 else { return nil }
        var parts: [String] = []
        for field in fields {
            let part = field.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !part.isEmpty else { continue }
            guard !Clip.plain(part).possiblySensitive else { return nil }
            parts.append(part)
        }
        return parts
    }
}

struct QueueView: View {
    @ObservedObject var model: PanelModel
    @State private var mode = SplitMode.automatic
    @State private var separator = ""
    @State private var draft: PasteSequence?

    private var splitting: Bool { model.page == .split }
    private var queue: PasteSequence? { splitting ? draft : model.sequence }

    private func rebuild() {
        guard let source = model.history.entries.first(where: { $0.id == model.toolSourceID }),
            let parts = mode.parts(source.text, custom: separator)
        else {
            draft = nil
            return
        }
        draft = PasteSequence(source: source, parts: parts)
    }

    private func change(_ action: (inout PasteSequence) -> Void) {
        guard var updated = queue else { return }
        action(&updated)
        if splitting {
            draft = updated
        } else {
            model.sequence = updated
            model.onSequenceChange?()
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if splitting {
                Picker("分隔符", selection: $mode) {
                    ForEach(SplitMode.allCases, id: \.self) { mode in Text(mode.rawValue).tag(mode) }
                }
                .pickerStyle(.segmented)
                if mode == .custom {
                    TextField("输入分隔符，例如 ||", text: $separator).textFieldStyle(.roundedBorder)
                }
            }
            if let queue {
                let clips = queue.sourceID == nil
                    ? Dictionary(uniqueKeysWithValues: model.history.entries.map { ($0.id, $0) })
                    : [:]
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 3) {
                            ForEach(Array(queue.ids.enumerated()), id: \.element) { i, id in
                                HStack(spacing: 12) {
                                    Text("\(i + 1)").monospacedDigit().frame(width: 32)
                                    Button {
                                        change { $0.select(i) }
                                    } label: {
                                        Text(queue.part(id)?.title ?? clips[id]?.title ?? "记录已移除")
                                            .lineLimit(1)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .contentShape(Rectangle())
                                    }
                                    Button { change { $0.move(i, by: -1) } } label: {
                                        Image(systemName: "chevron.up")
                                    }
                                    .disabled(i == 0)
                                    .help("上移")
                                    Button { change { $0.move(i, by: 1) } } label: {
                                        Image(systemName: "chevron.down")
                                    }
                                    .disabled(i + 1 == queue.ids.count)
                                    .help("下移")
                                    Button { change { $0.remove(i) } } label: {
                                        Image(systemName: "minus.circle")
                                    }
                                    .disabled(queue.ids.count <= (splitting ? 2 : 1))
                                    .help("移出队列，不删除历史")
                                }
                                .padding(10)
                                .background(
                                    i == queue.index ? model.style.tint.opacity(0.16) : .clear,
                                    in: RoundedRectangle(cornerRadius: 8)
                                )
                                .id(id)
                            }
                        }
                    }
                    .onAppear { proxy.scrollTo(queue.current, anchor: .center) }
                    .onChange(of: queue.current) { _, id in proxy.scrollTo(id) }
                }
                Divider()
                HStack {
                    Text("下一条  \(queue.progress)").monospacedDigit()
                    Spacer()
                    Button("上一条") { change { $0.select(queue.index - 1) } }.disabled(queue.index == 0)
                    Button("跳过") { change { $0.select(queue.index + 1) } }
                        .disabled(queue.index + 1 == queue.ids.count)
                    if splitting {
                        Button("开始顺序粘贴") { model.startSequence(queue) }
                            .buttonStyle(.borderedProminent)
                    } else {
                        Button("结束队列", role: .destructive) { model.stopSequence() }
                        Button("返回列表") { model.closeTools() }.buttonStyle(.bordered)
                    }
                }
            } else {
                Text("请拆分为 2–200 个非空项。输入限 256 KiB，不支持疑似敏感内容。")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Text(model.notice.isEmpty ? "忽略空项。点击指定下一条，在目标输入框按 ⌃⌥ V 逐条粘贴。" : model.notice)
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(18)
        .onAppear { if splitting { rebuild() } }
        .onChange(of: mode) { rebuild() }
        .onChange(of: separator) { rebuild() }
    }
}
