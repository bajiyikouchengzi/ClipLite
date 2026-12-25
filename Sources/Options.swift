import SwiftUI

struct ListStyleOptions: Codable {
    var fontSize = 14.0
    var lineHeight = 44.0
    var opacity = 1.0
    var icons = true
    var time = true
    var footer = true
    var remember = false
    var accent = "蓝色"
    var solid = false

    var tint: Color {
        switch accent {
        case "青绿": return .teal
        case "紫色": return .purple
        case "橙色": return .orange
        default: return .blue
        }
    }
}

struct StyleSettings: View {
    @ObservedObject var model: PanelModel

    var body: some View {
        Group {
            LabeledContent("列表密度") {
                Picker("", selection: $model.style.lineHeight) {
                    Text("紧凑").tag(36.0)
                    Text("标准").tag(44.0)
                    Text("宽松").tag(52.0)
                }
                .labelsHidden().pickerStyle(.segmented).frame(width: 232)
            }
            LabeledContent("文字大小") {
                Slider(
                    value: Binding(
                        get: { model.style.fontSize },
                        set: { size in
                            if size.rounded() != model.style.fontSize { model.style.fontSize = size.rounded() }
                        }
                    ),
                    in: 12...18
                )
                .frame(width: 184)
                Text("\(Int(model.style.fontSize)) pt").monospacedDigit()
            }
            LabeledContent("强调色") {
                ForEach(["蓝色", "青绿", "紫色", "橙色"], id: \.self) { name in
                    Button {
                        model.style.accent = name
                    } label: {
                        Circle().fill(ListStyleOptions(accent: name).tint)
                            .frame(width: 20, height: 20)
                            .overlay {
                                if model.style.accent == name {
                                    Image(systemName: "checkmark").foregroundStyle(.white).font(.caption.bold())
                                }
                            }
                    }
                    .help(name)
                }
            }
            Divider()
            LabeledContent("背景") {
                Picker("", selection: $model.style.solid) {
                    Text("磨砂").tag(false)
                    Text("纯色").tag(true)
                }
                .labelsHidden().pickerStyle(.segmented).frame(width: 164)
                Slider(value: $model.style.opacity, in: 0.25...1).frame(width: 100)
                    .disabled(model.style.solid)
            }
            HStack(spacing: 20) {
                Toggle("来源图标", isOn: $model.style.icons)
                Toggle("时间", isOn: $model.style.time)
                Toggle("底栏", isOn: $model.style.footer)
                Toggle("记住预览", isOn: $model.style.remember)
            }
            .toggleStyle(.checkbox)
            Text("隐藏底栏后仍可按 ⌘K 打开快捷操作。").foregroundStyle(.secondary).font(.caption)
        }
    }
}
