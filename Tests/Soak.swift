import AppKit

// 在登录桌面会话运行，参数为秒数。只使用命名剪贴板和屏幕外面板，不注册热键。
@main
enum Soak {
    static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    static func wait(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    static func sample(_ start: TimeInterval, round: Int, model: PanelModel) {
        var usage = rusage_info_v2()
        let status = withUnsafeMutablePointer(to: &usage) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(getpid(), RUSAGE_INFO_V2, $0)
            }
        }
        precondition(status == 0)
        let history = model.history
        precondition(history.entries.count <= history.limit && history.byteCount <= History.byteLimit)
        precondition(history.byteCount == history.entries.reduce(0) { $0 + $1.size })
        precondition(history.searchBytes == history.entries.reduce(0) { $0 + $1.searchBytes })
        print(Int(now - start), round, history.entries.count, history.byteCount, usage.ri_phys_footprint)
        fflush(stdout)
    }

    static func main() {
        let duration = Double(CommandLine.arguments.dropFirst().first ?? "180") ?? 0
        precondition(duration >= 1 && duration.isFinite, "需要正数秒数")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let model = PanelModel(defaults: nil)
        let app = AppDelegate(model: model, board: board)
        app.configurePanel()
        let panel = app.panel!
        panel.setFrameOrigin(NSPoint(x: -100000, y: -100000))
        defer { model.finish() }
        guard let code = MediaTask.qrCode("ClipLite"), let png = MediaTask.encode(code) else {
            fatalError("合成图生成失败")
        }
        for i in 0..<499 {
            model.add(.plain("剪贴板测试记录 \(i)"), keepSelection: false)
        }
        // 首次超时必须来自实际定时器，而非历史容量淘汰或手动调用清理。
        model.sensitiveMinutes = 1
        model.add(.plain("验证码：123456"), keepSelection: false)
        precondition(model.selected?.isTemporary == true)
        let start = now
        var round = 0
        var nextSample = start + 30
        print("秒 轮数 条数 原始字节 进程内存足迹字节")
        sample(start, round: round, model: model)
        repeat {
            autoreleasepool {
                round += 1
                if now - start > 62 {
                    precondition(!model.history.entries.contains(where: \.isTemporary))
                }
                let imageRound = round.isMultiple(of: 5)
                if imageRound {
                    let image = Clip(kind: .image, text: "合成图 \(round)", data: png)
                    model.add(image, keepSelection: false)
                    precondition(image.thumbnail(pixels: 720) != nil)
                } else {
                    board.clearContents()
                    precondition(board.setString("剪贴板样本 \(round)", forType: .string))
                    guard let clip = Clip.read(from: board, app: nil) else { fatalError("读取失败") }
                    model.add(clip, keepSelection: false)
                }
                panel.orderFrontRegardless()
                model.query = "过期请求"
                model.query = imageRound ? "img:" : (round.isMultiple(of: 2) ? "jtb" : "剪贴板")
                let timeout = now + 10
                while model.searching && now < timeout {
                    wait(0.005)
                }
                precondition(!model.searching && model.results.first?.id == model.history.entries.first?.id)
                wait(0.03)
                panel.orderOut(nil)
                model.resetBrowser()
                if round.isMultiple(of: 100) { model.releaseCaches() }
                wait(duration >= 3600 ? 1 : 0.11)
            }
            if now >= nextSample {
                sample(start, round: round, model: model)
                nextSample = now + 30
            }
        } while now - start < duration
        wait(2)
        sample(start, round: round, model: model)
    }
}
