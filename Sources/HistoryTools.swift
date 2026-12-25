import Foundation

struct HistoryFilter {
    enum Period: String, CaseIterable {
        case all = "全部时间"
        case hour = "最近一小时"
        case today = "今天"
        case week = "最近七天"
        case older = "三十天前"
        case custom = "自定义日期"
    }

    var kind = Category.all
    var period = Period.all
    var includeFavorites = false
    var start = Date()
    var end = Date()

    func matches(in history: History, now: Date = Date()) -> Set<UUID> {
        let calendar = Calendar.current
        let cutoff: Date
        var upperBound = Date.distantFuture
        switch period {
        case .all: cutoff = .distantPast
        case .hour: cutoff = now.addingTimeInterval(-3600)
        case .today: cutoff = calendar.startOfDay(for: now)
        case .week: cutoff = calendar.date(byAdding: .day, value: -7, to: now) ?? now
        case .older: cutoff = calendar.date(byAdding: .day, value: -30, to: now) ?? .distantPast
        case .custom:
            cutoff = calendar.startOfDay(for: start)
            // 结束日期含当天，按本地日历计算次日零点，兼容夏令时。
            guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: end))
            else { return [] }
            upperBound = tomorrow
        }
        return Set(
            history.entries.compactMap { clip in
                guard includeFavorites || !clip.favorite, kind == .all || kind == clip.kind else {
                    return nil
                }
                let matchesTime = period == .older ? clip.date < cutoff : clip.date >= cutoff && clip.date < upperBound
                return matchesTime ? clip.id : nil
            })
    }
}

enum LinkCleaner {
    private static let tracking: Set<String> = [
        "utm_source", "utm_medium", "utm_campaign", "utm_term", "utm_content", "utm_id",
        "utm_source_platform", "utm_creative_format", "utm_marketing_tactic",
        "gclid", "dclid", "fbclid", "msclkid", "mc_cid", "mc_eid", "igshid", "ttclid",
    ]

    static func clean(_ text: String) -> String? {
        guard text.utf8.count <= 65536, let query = text.firstIndex(of: "?"),
            let components = URLComponents(string: text), let scheme = components.scheme?.lowercased(),
            ["http", "https"].contains(scheme), components.host?.isEmpty == false,
            components.user == nil, components.password == nil
        else { return nil }

        // 只删已知跟踪参数，保留原始编码、重复业务参数、顺序和片段，遇签名链接整条跳过。
        let end = text.firstIndex(of: "#") ?? text.endIndex
        guard query < end else { return nil }
        let fields = text[text.index(after: query)..<end].split(
            separator: "&", omittingEmptySubsequences: false)
        var kept: [Substring] = []
        for field in fields {
            let rawKey = field.prefix { $0 != "=" }
            guard let key = rawKey.removingPercentEncoding?.lowercased(),
                !["sig", "sign", "signature", "token", "access_token", "hmac", "policy", "expires"].contains(
                    key),
                !key.hasPrefix("x-amz-"), !key.hasPrefix("x-goog-"), !key.hasSuffix("-signature")
            else { return nil }
            if !tracking.contains(key) { kept.append(field) }
        }
        guard kept.count != fields.count else { return nil }
        let suffix = kept.isEmpty ? "" : "?" + kept.joined(separator: "&")
        return String(text[..<query]) + suffix + String(text[end...])
    }
}
