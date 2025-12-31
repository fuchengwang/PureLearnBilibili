import Foundation

// 中文说明：MVP 只解析包含 BV 的链接（不处理 b23.tv 短链跳转）。
// 规则：识别 bvid（BV...）与可选的 ?p= 分P。

enum BilibiliURL {
    struct Parsed: Equatable {
        let bvid: String
        let page: Int
        let canonicalURL: URL
    }

    static func parse(_ raw: String) -> Parsed? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed) else { return nil }

        let text = trimmed

        // 提取 BV 号
        let bvidRegex = try? NSRegularExpression(pattern: "BV[0-9A-Za-z]{10}")
        let range = NSRange(location: 0, length: (text as NSString).length)
        guard
            let match = bvidRegex?.firstMatch(in: text, range: range),
            let bvidRange = Range(match.range, in: text)
        else {
            return nil
        }
        let bvid = String(text[bvidRange])

        // 提取分P（默认 1）
        var page = 1
        if let components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            for item in components.queryItems ?? [] {
                if item.name == "p", let value = item.value, let p = Int(value), p > 0 {
                    page = p
                }
            }
        }

        // 生成规范链接，后续统一用这个加载
        var canonical = URLComponents()
        canonical.scheme = "https"
        canonical.host = "www.bilibili.com"
        canonical.path = "/video/\(bvid)/"
        canonical.queryItems = [URLQueryItem(name: "p", value: String(page))]

        guard let canonicalURL = canonical.url else { return nil }
        return Parsed(bvid: bvid, page: page, canonicalURL: canonicalURL)
    }
}
