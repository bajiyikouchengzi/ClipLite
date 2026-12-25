import SwiftUI

struct WelcomeContent: View {
    @ObservedObject var model: PanelModel

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().frame(width: 82, height: 82)
                .accessibilityHidden(true)
            Text("欢迎使用 ClipLite")
                .font(.system(size: 23, weight: .semibold))
                .padding(.top, 6)
            Text("从菜单栏找回复制过的内容，历史默认在退出时清空。")
                .foregroundStyle(.secondary)
                .padding(.top, 6)
            VStack(spacing: 12) {
                hint("square.on.square", "呼出剪贴板", model.shortcutActive ? model.shortcut.label : "菜单栏")
                hint("arrow.left.arrow.right", "切换分类", "←  →")
                hint("command", "查看快捷操作", "⌘ K")
            }
            .frame(width: 248)
            .padding(16)
            .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 14))
            .padding(.vertical, 22)
            Button {
                model.finishWelcome()
            } label: {
                Text("开始使用")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 148, height: 34)
                    .background(model.style.tint.gradient, in: RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)
            Spacer()
        }
        .font(.system(size: 13))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func hint(_ symbol: String, _ title: String, _ keys: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).frame(width: 18).foregroundStyle(model.style.tint)
            Text(title)
            Spacer()
            Keycap(keys)
        }
    }
}

struct HistoryCleanupView: View {
    @ObservedObject var model: PanelModel
    let dismiss: () -> Void
    @State private var filter = HistoryFilter()
    @State private var pending: Set<UUID>?

    var body: some View {
        let matches = filter.matches(in: model.history)
        VStack(alignment: .leading, spacing: 16) {
            Text("清理剪贴板历史").font(.headline)
            Group {
                Picker("内容类型", selection: $filter.kind) {
                    ForEach([Category.all, .text, .link, .image, .file], id: \.self) { kind in
                        Text(kind.rawValue).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
                Picker("时间范围", selection: $filter.period) {
                    ForEach(HistoryFilter.Period.allCases, id: \.self) { period in
                        Text(period.rawValue).tag(period)
                    }
                }
                .fixedSize()
                if filter.period == .custom {
                    HStack {
                        DatePicker("开始", selection: $filter.start, in: ...filter.end, displayedComponents: .date)
                        DatePicker("结束", selection: $filter.end, in: filter.start..., displayedComponents: .date)
                    }
                    .datePickerStyle(.field)
                    .fixedSize()
                }
                Toggle("同时删除范围内的收藏", isOn: $filter.includeFavorites)
                    .toggleStyle(.checkbox)
            }
            .disabled(pending != nil)
            Divider()
            Text(filter.includeFavorites ? "包含收藏，不影响常用片段和原始文件。" : "保留收藏、常用片段和原始文件。")
                .foregroundStyle(.secondary)
            HStack {
                if let pending {
                    Text("将删除 \(pending.count) 条记录，此操作不可撤销。")
                    Spacer()
                    Button("返回") { self.pending = nil }
                    Button("确认删除", role: .destructive) {
                        model.clear(ids: pending, includeFavorites: filter.includeFavorites)
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                } else {
                    Text("共 \(matches.count) 条符合条件").foregroundStyle(.secondary)
                    Spacer()
                    Button("取消", action: dismiss)
                    // 确认期间新复制的条目不属于这次清理。
                    Button("清理…") { pending = matches }
                        .buttonStyle(.bordered)
                        .disabled(matches.isEmpty)
                }
            }
        }
        .font(.system(size: 13))
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
