import Foundation

/// 决定某条 OTP 账户该去哪个域名取站点图标。
///
/// OTP 元数据里没有网址，只有 issuer / account。这里按"明确覆盖 > issuer 里的网址
/// > account 里的邮箱域名 > 常见服务名映射"的顺序推断；推不出来就返回 nil，
/// 界面回退成首字母彩色标。整个模块不联网，只做纯字符串判断。
public enum OTPIconDomain {
    /// 常见服务的域名。键是去掉空格/符号后的折叠形式，值必须是裸域名。
    /// 只收公开、稳定的官网；私有服务请由用户通过 `iconDomain` 覆盖。
    private static let aliases: [String: String] = [
        "1password": "1password.com",
        "alibaba": "alibaba.com",
        "aliyun": "aliyun.com",
        "amazon": "amazon.com",
        "anthropic": "anthropic.com",
        "apple": "apple.com",
        "auth0": "auth0.com",
        "aws": "aws.amazon.com",
        "baidu": "baidu.com",
        "battle.net": "battle.net",
        "battlenet": "battle.net",
        "binance": "binance.com",
        "bitbucket": "bitbucket.org",
        "bitwarden": "bitwarden.com",
        "bilibili": "bilibili.com",
        "cloudflare": "cloudflare.com",
        "coinbase": "coinbase.com",
        "digitalocean": "digitalocean.com",
        "discord": "discord.com",
        "dropbox": "dropbox.com",
        "facebook": "facebook.com",
        "figma": "figma.com",
        "github": "github.com",
        "gitlab": "gitlab.com",
        "google": "google.com",
        "instagram": "instagram.com",
        "jd": "jd.com",
        "linkedin": "linkedin.com",
        "m-team": "m-team.cc",
        "microsoft": "microsoft.com",
        "mteam": "m-team.cc",
        "netflix": "netflix.com",
        "notion": "notion.so",
        "okta": "okta.com",
        "openai": "openai.com",
        "paypal": "paypal.com",
        "qq": "qq.com",
        "reddit": "reddit.com",
        "slack": "slack.com",
        "spotify": "spotify.com",
        "steam": "steamcommunity.com",
        "stripe": "stripe.com",
        "taobao": "taobao.com",
        "tencent": "tencent.com",
        "tmall": "tmall.com",
        "twitter": "x.com",
        "vercel": "vercel.com",
        "wechat": "weixin.qq.com",
        "weibo": "weibo.com",
        "weixin": "weixin.qq.com",
        "x": "x.com",
        "zhihu": "zhihu.com",
        "zoom": "zoom.us",
    ]

    public static func inferred(for account: OTPAccount) -> String? {
        if let explicit = normalized(account.iconDomain) { return explicit }

        if let host = host(in: account.issuer) { return host }

        if let emailHost = emailHost(in: account.account) { return emailHost }

        if let mapped = alias(for: account.issuer) { return mapped }

        if let host = host(in: account.account) { return host }

        return nil
    }

    /// 把用户输入或 URL 归一成裸域名；不合法返回 nil，绝不把带路径/空格的字符串
    /// 直接拼进请求 URL。
    public static func normalized(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.contains("://") {
            return host(from: trimmed)
        }

        var value = trimmed.lowercased()
        if let slash = value.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) {
            value = String(value[..<slash])
        }
        value = value.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return isHost(value) ? value : nil
    }

    private static func host(in raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // 没有协议时只在看起来像域名的情况下才走 URL 解析，避免把 "Aliyun"
        // 这类纯服务名误判成主机名。
        let candidate: String
        if trimmed.contains("://") {
            candidate = trimmed
        } else if trimmed.contains(".") && !trimmed.contains(" ") {
            candidate = "https://\(trimmed)"
        } else {
            return nil
        }

        guard let components = URLComponents(string: candidate),
              let host = cleanHost(components.host),
              isHost(host) else { return nil }
        return host
    }

    private static func host(from urlString: String) -> String? {
        guard let components = URLComponents(string: urlString),
              let host = cleanHost(components.host),
              isHost(host) else { return nil }
        return host
    }

    private static func emailHost(in raw: String) -> String? {
        guard let at = raw.lastIndex(of: "@") else { return nil }
        let tail = raw[raw.index(after: at)...]
        let domain = tail.split(whereSeparator: { $0 == " " || $0 == ")" || $0 == ">" }).first
        guard let domain else { return nil }
        return normalized(String(domain))
    }

    private static func alias(for raw: String) -> String? {
        let folded = raw.lowercased().filter { $0.isLetter || $0.isNumber }
        guard !folded.isEmpty else { return nil }

        // 长键优先，避免 "x" 这种短键把 "xiaomi" 也吃掉；4 个字符以上的键
        // 允许前缀匹配，覆盖 "M-Team - TP" / "Aliyun (Aliyun)" 这类写法。
        for (key, domain) in aliases.sorted(by: { $0.key.count > $1.key.count }) {
            if folded == key { return domain }
            if key.count >= 4, folded.hasPrefix(key) { return domain }
        }
        return nil
    }

    private static func cleanHost(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let host = raw.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return host.isEmpty ? nil : host
    }

    private static func isHost(_ raw: String) -> Bool {
        guard raw.count >= 4, raw.count <= 253 else { return false }
        let labels = raw.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2 else { return false }
        guard labels.allSatisfy({ label in
            !label.isEmpty
                && label.count <= 63
                && label.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
                && !label.hasPrefix("-")
                && !label.hasSuffix("-")
        }) else { return false }
        guard let tld = labels.last, tld.count >= 2,
              tld.contains(where: { $0.isLetter }) else { return false }
        return true
    }
}
