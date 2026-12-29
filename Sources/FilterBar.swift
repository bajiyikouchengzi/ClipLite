import SwiftUI

struct QuickFilters: Equatable {
    enum Period: String, CaseIterable {
        case all = "时间"
        case today = "今天"
        case yesterday = "昨天"
        case week = "近七天"
    }

    var period = Period.all
    var source = ""
    var tag = ""
    var favorite = false

    func apply(_ clips: [Clip], now: Date = Date()) -> [Clip] {
        guard self != QuickFilters() else { return clips }
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: now)
        let lower: Date?
        let upper: Date?
        switch period {
        case .all:
            lower = nil
            upper = nil
        case .yesterday:
            lower = calendar.date(byAdding: .day, value: -1, to: start)
            upper = start
        case .today, .week:
            lower = calendar.date(byAdding: .day, value: period == .today ? 0 : -6, to: start)
            upper = calendar.date(byAdding: .day, value: 1, to: start)
        }
        // 直接匹配完整应用名，避免将带空格的来源拆成多个查询词。
        return clips.filter { clip in
            if let lower, clip.date < lower { return false }
            if let upper, clip.date >= upper { return false }
            if favorite && !clip.favorite { return false }
            if !source.isEmpty && source != clip.source { return false }
            return tag.isEmpty || clip.tags?.contains(tag) == true
        }
    }
}

struct FilterBar: View {
    @ObservedObject var model: PanelModel

    var body: some View {
        let items = model.history.entries
        HStack(spacing: 6) {
            Picker("时间", selection: $model.filters.period) {
                ForEach(QuickFilters.Period.allCases, id: \.self) { value in
                    Text(value.rawValue).tag(value)
                }
            }
            Picker("来源", selection: $model.filters.source) {
                Text("全部来源").tag("")
                ForEach(Set(items.map(\.source)).sorted(), id: \.self) { value in
                    Text(value).tag(value)
                }
            }
            Picker("标签", selection: $model.filters.tag) {
                Text("全部标签").tag("")
                ForEach(Set(items.flatMap { $0.tags ?? [] }).sorted(), id: \.self) { value in
                    Text(value).tag(value)
                }
            }
            Button {
                model.filters.favorite.toggle()
            } label: {
                Label("收藏", systemImage: model.filters.favorite ? "star.fill" : "star")
                    .foregroundStyle(model.filters.favorite ? model.style.tint : Color.primary)
            }
            .fixedSize()
            Button("重置") { model.filters = QuickFilters() }
                .foregroundStyle(model.style.tint)
                .fixedSize()
        }
        .labelsHidden()
        .buttonStyle(.bordered)
        .controlSize(.small)
        .padding(.horizontal, 19)
        .padding(.bottom, 6)
    }
}
