import Foundation

@main
enum SearchPerformance {
    static func measure(_ body: () -> Void) -> Double {
        let start = ProcessInfo.processInfo.systemUptime
        body()
        return (ProcessInfo.processInfo.systemUptime - start) * 1000
    }

    static func main() {
        for count in [500, 2000] {
            let sources = ["备忘录", "微信", "访达", "Safari"]
            let subjects = ["项目评审", "开发日志", "会议记录", "版本规划", "文档归档", "搜索优化"]
            let clips = (0..<count).map { index in
                Clip(
                    kind: .text,
                    text: "\(subjects[index % subjects.count])第\(index)次：剪贴板工具的窗口交互与快捷操作",
                    source: sources[index % sources.count]
                )
            }
            var insertion: [Double] = []
            var cold: [Double] = []
            var warm: [Double] = []
            var literal: [Double] = []
            for _ in 0..<3 {
                var history = History(limit: count)
                insertion.append(
                    measure {
                        for clip in clips { history.add(clip) }
                    })
                precondition(history.entries.count == count)
                let search = ClipSearch()
                func lookup(_ query: String) -> Double {
                    var elapsed: Double?
                    let start = ProcessInfo.processInfo.systemUptime
                    search.find(history.entries, query: query) { matches in
                        elapsed = (ProcessInfo.processInfo.systemUptime - start) * 1000
                        precondition(matches.count == count)
                    }
                    while elapsed == nil {
                        precondition(ProcessInfo.processInfo.systemUptime - start < 30)
                        RunLoop.current.run(until: Date().addingTimeInterval(0.001))
                    }
                    return elapsed!
                }
                cold.append(lookup("jtb"))
                for _ in 0..<5 {
                    warm.append(lookup("jiantie"))
                    literal.append(lookup("窗口"))
                }
            }
            func median(_ values: [Double]) -> String {
                String(format: "%.2f", values.sorted()[values.count / 2])
            }
            print(
                "\(count) 条：逐条插入 \(median(insertion)) ms，首次拼音 \(median(cold)) ms，缓存拼音 \(median(warm)) ms，中文 \(median(literal)) ms"
            )
        }
    }
}
