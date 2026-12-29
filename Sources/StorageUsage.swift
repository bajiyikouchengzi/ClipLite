import SwiftUI

struct StorageUsage: View {
    @ObservedObject var model: PanelModel
    @State private var disk: (database: Int, snippets: Int)?

    private struct DiskSnapshot: Equatable {
        let newest: UUID?
        let count: Int
        let bytes: Int
        let encrypted: Bool
        let snippets: Int
    }

    static func breakdown(_ history: History) -> [Category: Int] {
        // 按类型统计原始负载，不解码图片，也不把文件引用当成原文件。
        history.entries.reduce(into: [:]) { totals, clip in
            totals[clip.kind, default: 0] += clip.size
        }
    }

    private func size(_ bytes: Int) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        if bytes < 1024 * 1024 { return String(format: "%.1f KiB", Double(bytes) / 1024) }
        return String(format: "%.1f MiB", Double(bytes) / 1048576)
    }

    var body: some View {
        let history = model.history
        let totals = Self.breakdown(history)
        let snapshot = DiskSnapshot(
            newest: history.entries.first?.id,
            count: history.entries.count,
            bytes: history.byteCount,
            encrypted: model.encryptHistory,
            snippets: model.snippets.count
        )
        VStack(alignment: .leading, spacing: 10) {
            LabeledContent("历史记录", value: "\(history.entries.count) / \(history.limit) 条")
            ProgressView(value: Double(history.entries.count), total: Double(history.limit))
            LabeledContent("历史原始内容", value: "\(size(history.byteCount)) / 48 MiB")
            ProgressView(value: Double(history.byteCount), total: Double(History.byteLimit))
            HStack {
                ForEach([Category.text, .image, .link, .file], id: \.self) { type in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(type == .file ? "文件引用" : type.rawValue).foregroundStyle(.secondary)
                        Text(size(totals[type, default: 0]))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .font(.caption)
            Text("任一上限达到后优先移除最早的非收藏。原始内容大小不等于应用内存。")
                .font(.caption)
                .foregroundStyle(.secondary)
            LabeledContent("本地数据库", value: disk.map { size($0.database) } ?? "…")
            LabeledContent("片段文件", value: disk.map { size($0.snippets) } ?? "…")
            HStack {
                Button("释放图片和搜索缓存") {
                    model.releaseCaches()
                    model.flash("已释放缓存，历史记录不变")
                }
                .foregroundStyle(Color.accentColor)
                Spacer()
                Text("清理历史请前往「隐私」").foregroundStyle(.secondary)
            }
        }
        .monospacedDigit()
        .task(id: snapshot) {
            let usage = await model.diskUsage()
            if !Task.isCancelled { disk = usage }
        }
    }
}
