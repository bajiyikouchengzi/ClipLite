import SwiftUI

struct ClipFile {
    static let textTypes = ["txt", "md", "json", "sql", "csv", "xml", "html"]
    let name: String
    let bytes: Data

    static func formats(_ clip: Clip) -> [String] {
        if clip.kind == .image {
            return [clip.format == NSPasteboard.PasteboardType.tiff.rawValue ? "tiff" : "png"]
        }
        return textTypes
    }

    init?(_ clip: Clip, base: String, ext: String) {
        let stem = base.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clip.isTemporary, !clip.possiblySensitive, !stem.isEmpty, !stem.hasPrefix("."),
            stem.utf8.count <= 180, stem.rangeOfCharacter(from: .controlCharacters) == nil,
            !stem.contains("/"), !stem.contains(":"), Self.formats(clip).contains(ext)
        else { return nil }
        name = stem + "." + ext
        switch clip.kind {
        case .text, .link:
            if let payload = clip.payload {
                guard let raw = try? payload.read() else { return nil }
                bytes = raw
            } else {
                bytes = Data(clip.text.utf8)
            }
        case .image:
            guard let data = clip.data else { return nil }
            bytes = data
        default: return nil
        }
    }

    // 仅用户明确复制或拖出时落盘。独立目录避免同名覆盖，不清理用户另存的文件。
    func temporaryURL() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ClipLite-" + UUID().uuidString)
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]
        )
        let file = folder.appending(path: name)
        do {
            try bytes.write(to: file, options: .withoutOverwriting)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        return file
    }
}

extension PanelModel {
    func stageFile(_ file: ClipFile) -> URL? {
        do {
            let url = try file.temporaryURL()
            temporaryFiles.insert(url)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1800) { [weak self] in
                self?.discardFile(url)
            }
            return url
        } catch {
            flash("临时文件创建失败，请检查磁盘空间")
            return nil
        }
    }

    func discardFile(_ url: URL) {
        guard temporaryFiles.remove(url) != nil else { return }
        // 只删除创建的文件与空目录，不递归删除目标程序额外写入的内容。
        _ = unlink(url.path)
        _ = rmdir(url.deletingLastPathComponent().path)
    }

    func saveFile(_ file: ClipFile) {
        let picker = NSSavePanel()
        picker.nameFieldStringValue = file.name
        guard let url = dialog(picker) else { return }
        do {
            try file.bytes.write(to: url, options: .atomic)
            closeTools()
            flash("已保存文件")
        } catch {
            flash("无法写入，请检查目标目录")
        }
    }
}

struct FileExportView: View {
    @ObservedObject var model: PanelModel
    let clip: Clip
    @State private var base = "ClipLite"
    @State private var ext: String

    init(model: PanelModel, clip: Clip) {
        self.model = model
        self.clip = clip
        _ext = State(initialValue: ClipFile.formats(clip)[0])
    }

    var body: some View {
        let file = ClipFile(clip, base: base, ext: ext)
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                TextField("文件名（不含扩展名）", text: $base).textFieldStyle(.roundedBorder)
                Picker("格式", selection: $ext) {
                    ForEach(ClipFile.formats(clip), id: \.self) { value in
                        Text("." + value).tag(value)
                    }
                }
                .frame(width: 130)
            }
            VStack(spacing: 8) {
                Image(systemName: "doc.badge.arrow.up").font(.largeTitle).foregroundStyle(model.style.tint)
                Text(file?.name ?? "请检查文件名和内容").lineLimit(1)
                Text("将文件拖到访达或聊天窗口").font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(model.style.tint.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
            .onDrag {
                guard let file, let url = model.stageFile(file) else { return NSItemProvider() }
                return NSItemProvider(object: url as NSURL)
            }
            Text(clip.kind == .image ? "保留原图及格式，不重新编码。" : "按 UTF-8 原样写入，更改扩展名不会转换内容。")
            Text("复制或拖出时会创建明文临时文件，30 分钟后或正常退出时清理。长期保留请另存。")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Text(model.notice).lineLimit(1)
                Spacer()
                Button("另存为…") {
                    if let file { model.saveFile(file) }
                }
                .buttonStyle(.bordered)
                Button("复制为文件") {
                    guard let file, let url = model.stageFile(file) else { return }
                    model.closeTools()
                    model.onUse?(Clip(kind: .file, text: url.absoluteString), false)
                }
                .buttonStyle(.borderedProminent)
            }
            .disabled(file == nil)
        }
        .padding(22)
    }
}
