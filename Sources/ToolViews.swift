import SwiftUI

struct DragHandle: NSViewRepresentable {
    let onDrag: (() -> Void)?

    final class Grip: NSView {
        var finished: (() -> Void)?

        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
            finished?()
        }
    }

    func makeNSView(context: Context) -> Grip {
        Grip()
    }

    func updateNSView(_ view: Grip, context: Context) {
        view.finished = onDrag
    }
}

struct ToolContent: View {
    @ObservedObject var model: PanelModel
    @FocusState var focused: Bool
    @State private var hovered: Command?

    var heading: String {
        switch model.page {
        case .split: return "拆分并顺序粘贴"
        case .queue: return "管理粘贴队列"
        case .exportFile: return "生成文件"
        case .snippet: return "常用片段"
        case .tags: return "设置标签"
        case .deleteSnippet: return "删除片段"
        case .recognizing: return "识别图片文字"
        default: return model.draftTitle
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button {
                    model.closeTools()
                } label: {
                    Image(systemName: "chevron.left").frame(width: 24, height: 28)
                }
                if model.page == .actions {
                    TextField("搜索操作…", text: $model.actionQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 18))
                        .focused($focused)
                } else {
                    Text(heading)
                        .font(.system(size: 16, weight: .semibold))
                    Spacer()
                }
                Button {
                    model.closeTools()
                } label: {
                    Keycap("Esc")
                }
            }
            .padding(.horizontal, 18)
            .frame(height: 58)
            Divider()
            switch model.page {
            case .actions: actions
            case .queue, .split: QueueView(model: model)
            case .exportFile:
                if let clip = model.history.entries.first(where: { $0.id == model.toolSourceID }) {
                    FileExportView(model: model, clip: clip)
                }
            case .editor: editor
            case .snippet: SnippetForm(model: model)
            case .tags:
                VStack(alignment: .leading, spacing: 18) {
                    TextField("工作  灵感  待处理", text: $model.tagText)
                        .textFieldStyle(.roundedBorder)
                        .focused($focused)
                    Text("用空格或逗号分隔，最多 12 个标签。搜索 #工作 快速查找。")
                        .foregroundStyle(.secondary)
                    Button("保存标签  ↩") { model.finishTags() }
                        .buttonStyle(.borderedProminent)
                }
                .padding(32)
                .frame(maxHeight: .infinity)
            case .deleteSnippet:
                VStack(spacing: 16) {
                    Text("删除「" + model.snippetDraft.name + "」？").lineLimit(2)
                    Text("此操作不可撤销").foregroundStyle(.secondary)
                    Button("确认删除", role: .destructive) { model.finishDeleteSnippet() }
                        .buttonStyle(.bordered)
                }
                .frame(maxHeight: .infinity)
            case .image:
                if let result = model.imageOutput, let thumbnail = result.thumbnail(pixels: 1200) {
                    Image(nsImage: thumbnail).resizable().interpolation(.none).scaledToFit().padding()
                    HStack(spacing: 20) {
                        Text(result.dimensions ?? "").foregroundStyle(.secondary)
                        Button("保存 PNG") {
                            if let data = result.data { model.saveImage(data, jpeg: false) }
                        }
                        Button("复制图片  ↩") { model.copyOutput() }.buttonStyle(.borderedProminent)
                    }.padding(.bottom, 18)
                }
            default:
                VStack(spacing: 12) {
                    ProgressView().controlSize(.small)
                    Text(model.page == .recognizing ? "正在本机识别中英文…" : "正在本机处理…").foregroundStyle(.secondary)
                    Button("取消") { model.closeTools() }.foregroundStyle(Color.accentColor)
                }
                .frame(maxHeight: .infinity)
            }
        }
        .onAppear { focused = true }
    }

    @ViewBuilder var actions: some View {
        let items = model.commands
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                LazyVStack(spacing: 3) {
                    if items.isEmpty {
                        Text("没有匹配的操作").foregroundStyle(.secondary).padding(32)
                    }
                    ForEach(Array(items.enumerated()), id: \.element) { index, command in
                        Button {
                            model.run(command)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: command.icon)
                                    .foregroundStyle(command == .remove ? Color.red : .secondary)
                                    .frame(width: 24)
                                Text(model.label(for: command))
                                Spacer()
                                if let shortcut = command.shortcut { Keycap(shortcut) }
                            }
                            .padding(.horizontal, 14)
                            .frame(height: 38)
                            .contentShape(Rectangle())
                            .background(
                                index == model.actionIndex
                                    ? Color.blue.opacity(0.15)
                                    : Color.primary.opacity(hovered == command ? 0.055 : 0),
                                in: RoundedRectangle(cornerRadius: 9)
                            )
                        }
                        .id(index)
                        .onHover { hovered = $0 ? command : nil }
                    }
                }
                .padding(10)
            }
            .onChange(of: model.actionIndex) { _, index in proxy.scrollTo(index) }
            .onChange(of: model.actionQuery) { _, _ in
                if !items.isEmpty { proxy.scrollTo(0, anchor: .top) }
            }
        }
        Divider()
        HStack {
            Text(model.selected?.title ?? "ClipLite").lineLimit(1).foregroundStyle(.secondary)
            Spacer()
            Keycap("↑ ↓")
            Text("选择")
            Keycap("↩")
            Text("执行")
        }
        .font(.system(size: 12))
        .padding(.horizontal, 20)
        .frame(height: 44)
    }

    var editor: some View {
        VStack(spacing: 0) {
            TextEditor(text: $model.draft)
                .font(.system(size: 14, design: .monospaced))
                .scrollContentBackground(.hidden)
                .focused($focused)
                .padding(16)
            Divider()
            HStack(spacing: 12) {
                Text(model.notice.isEmpty ? "原记录不变" : model.notice)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Button {
                    model.completeEdit(save: true)
                } label: {
                    HStack {
                        Keycap("⌘ S")
                        Text("另存")
                    }
                }
                Button {
                    model.completeEdit(save: false)
                } label: {
                    HStack {
                        Keycap("⌘ ↩")
                        Text(model.canPaste ? "粘贴" : "复制")
                    }
                }
            }
            .font(.system(size: 12))
            .padding(.horizontal, 18)
            .frame(height: 48)
        }
    }
}

// 无标题栏窗口额外提供一小块内侧拖拽区，不占用列表和滚动条的布局空间。
struct ResizeCorner: NSViewRepresentable {
    final class Grip: NSView {
        private var start: (frame: NSRect, mouse: NSPoint)?
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func resetCursorRects() {
            if #available(macOS 15.0, *) {
                addCursorRect(bounds, cursor: .frameResize(position: .bottomRight, directions: .all))
            } else {
                addCursorRect(bounds, cursor: .crosshair)
            }
        }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            if event.clickCount == 2 {
                (window.delegate as? AppDelegate)?.model.resetWindowSize()
                return
            }
            start = (window.frame, window.convertPoint(toScreen: event.locationInWindow))
        }

        override func mouseDragged(with event: NSEvent) {
            guard let window, let delegate = window.delegate as? AppDelegate, let start else { return }
            // 以屏幕坐标计算位移，固定左上角，避免窗口原点变化时产生抖动。
            let mouse = window.convertPoint(toScreen: event.locationInWindow)
            let proposed = NSSize(
                width: start.frame.width + mouse.x - start.mouse.x,
                height: start.frame.height + start.mouse.y - mouse.y
            )
            let size = delegate.windowWillResize(window, to: proposed)
            let rect = NSRect(
                x: start.frame.minX, y: start.frame.maxY - size.height,
                width: size.width, height: size.height
            )
            if rect != window.frame { window.setFrame(rect, display: true) }
        }

        override func mouseUp(with event: NSEvent) {
            guard let start else { return }
            self.start = nil
            (window?.delegate as? AppDelegate)?.finishResize(from: start.frame.size)
        }
    }

    func makeNSView(context: Context) -> Grip { Grip() }
    func updateNSView(_ view: Grip, context: Context) {}
}
