import Foundation

/// 密码管理器导出的 CSV（Apple Passwords、Bitwarden、其他带 OTP 列的表格）。
/// 只认表头里的 OTP、名称、用户名、网址四列；密码列不读取、不保留。
/// 行里没有 OTP 的条目按“纯密码”跳过，不计入 skipped。
extension OTPImportService {
    static func parseCSVIfPresent(_ text: String, now: Date) throws -> OTPImportReport? {
        var reader = CSVReader(text)
        guard let header = try reader.nextRow(), header.count >= 2 else { return nil }
        guard let otpIndex = column(header, aliases: otpColumns) else { return nil }

        let nameIndex = column(header, aliases: nameColumns)
        let accountIndex = column(header, aliases: accountColumns)
        let urlIndex = column(header, aliases: urlColumns)
        var collector = Collector(format: .csv, now: now)

        while let row = try reader.nextRow() {
            if row.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) { continue }
            let otp = value(row, at: otpIndex)
            guard !otp.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            let name = value(row, at: nameIndex)
            let account = value(row, at: accountIndex)
            var issuer = name
            if issuer.trimmingCharacters(in: .whitespaces).isEmpty {
                issuer = hostName(from: value(row, at: urlIndex))
            }
            collector.addLink(otp, fallbackIssuer: issuer, fallbackAccount: account)
        }
        return try collector.report()
    }

    private static func value(_ row: [String], at index: Int?) -> String {
        guard let index, row.indices.contains(index) else { return "" }
        return row[index]
    }

    private static func column(_ header: [String], aliases: Set<String>) -> Int? {
        header.firstIndex { aliases.contains(normalizedColumn($0)) }
    }

    private static func normalizedColumn(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .filter { $0.isLetter || $0.isNumber }
    }

    private static func hostName(from raw: String) -> String {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "" }
        let candidate = text.contains("://") ? text : "https://\(text)"
        guard let host = URLComponents(string: candidate)?.host, !host.isEmpty else { return "" }
        return host
    }

    private static let otpColumns: Set<String> = [
        "otpauth", "otpauthurl", "otpauthuri", "otp", "otpurl", "otpsecret", "otpkey",
        "totp", "totpsecret", "login.totp", "logintotp", "onetimepassword",
        "2fa", "twofactor", "verificationcode", "authenticatorcode",
        "验证码", "动态验证码", "一次性密码", "一次性验证码", "动态密码", "otp密钥",
    ].map(normalizedColumn).reduce(into: Set<String>()) { $0.insert($1) }

    private static let nameColumns: Set<String> = [
        "title", "name", "service", "issuer", "itemname", "accountname",
        "名称", "标题", "服务", "应用", "发行方",
    ].map(normalizedColumn).reduce(into: Set<String>()) { $0.insert($1) }

    private static let accountColumns: Set<String> = [
        "username", "login", "user", "email", "loginusername", "account",
        "用户名", "账号", "登录名", "邮箱",
    ].map(normalizedColumn).reduce(into: Set<String>()) { $0.insert($1) }

    private static let urlColumns: Set<String> = [
        "url", "website", "loginuri", "uri", "site",
        "网站", "网址", "链接",
    ].map(normalizedColumn).reduce(into: Set<String>()) { $0.insert($1) }
}

/// RFC 4180 读取器：逗号分隔、双引号包裹、`""` 转义、引号内可跨行、CRLF/LF。
/// 逐行产出，不把整份 CSV 留在内存里等 GC。
private struct CSVReader {
    let text: String
    var index: String.Index
    var malformed = false

    init(_ text: String) {
        self.text = text
        self.index = text.startIndex
    }

    mutating func nextRow() throws -> [String]? {
        guard index < text.endIndex else { return nil }
        var row: [String] = []
        var field = ""
        var quoted = false
        var atFieldStart = true

        while index < text.endIndex {
            let character = text[index]
            text.formIndex(after: &index)

            if quoted {
                if character == "\"" {
                    if index < text.endIndex, text[index] == "\"" {
                        text.formIndex(after: &index)
                        field.append("\"")
                    } else {
                        quoted = false
                    }
                } else {
                    field.append(character)
                }
                continue
            }

            switch character {
            case "\"" where atFieldStart:
                quoted = true
                atFieldStart = false
            case ",":
                row.append(field)
                field = ""
                atFieldStart = true
            case "\n":
                row.append(field)
                return row
            case "\r":
                if index < text.endIndex, text[index] == "\n" {
                    text.formIndex(after: &index)
                }
                row.append(field)
                return row
            default:
                field.append(character)
                atFieldStart = false
            }
        }
        guard !quoted else {
            malformed = true
            throw OTPImportFileError.invalidCSV
        }
        row.append(field)
        return row
    }
}
