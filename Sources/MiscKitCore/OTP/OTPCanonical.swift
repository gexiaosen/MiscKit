import Foundation

/// 账户字段的规范化。导入、手工录入和去重共用一套规则，避免同一条账户因为
/// “多了个换行 / 百分号编码 / 大小写不同”被当成两个。
public enum OTPCanonical {
    /// 最多两层 percent 解码，去掉 CR/LF/Tab，再削首尾空白。
    /// 只用于 issuer / account 这类展示字段；secret 由 `Base32` 严格校验，不走这里。
    public static func cleanText(_ value: String) -> String {
        var current = value
        for _ in 0..<2 {
            guard let decoded = current.removingPercentEncoding, decoded != current else { break }
            current = decoded
        }
        let stripped = current.filter { $0 != "\r" && $0 != "\n" && $0 != "\t" }
        return stripped.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 去掉账号里冗余的 `issuer:` 前缀（不区分大小写，且冒号后必须还有内容）。
    /// Bitwarden / Authenticator 导出的账号有时长成 `GitHub:alex@example.com`。
    public static func strippingIssuerPrefix(_ username: String, issuer: String) -> String {
        let cleanIssuer = cleanText(issuer)
        let cleanUsername = cleanText(username)
        guard !cleanIssuer.isEmpty, !cleanUsername.isEmpty else { return cleanUsername }
        let prefix = "\(cleanIssuer):"
        guard cleanUsername.count > prefix.count,
              cleanUsername.lowercased().hasPrefix(prefix.lowercased()) else {
            return cleanUsername
        }
        return cleanText(String(cleanUsername.dropFirst(prefix.count)))
    }

    /// 去重键：issuer / account 大小写不敏感，secret 先统一成标准 Base32，
    /// 再把算法、位数、周期一起带上。类型故意不进键：Steam 的位数是 5、
    /// Battle.net 是 8 位 TOTP，靠参数已经能区分。
    public static func deduplicationKey(issuer: String, account: String, secret: Data,
                                        algorithm: OTPAlgorithm, digits: Int,
                                        period: Int) -> String {
        [
            cleanText(issuer).lowercased(),
            cleanText(account).lowercased(),
            Base32.encode(secret),
            algorithm.rawValue,
            String(digits),
            String(period),
        ].joined(separator: "|")
    }
}
