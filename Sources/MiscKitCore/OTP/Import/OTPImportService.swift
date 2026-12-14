import Foundation

/// 外部验证器备份的读取入口。
///
/// 规则与 Safay 的 import 模块一致：先看文件结构判断格式，再决定要不要口令；
/// 不支持的条目跳过并计数，不让整份文件失败；文件上限 16 MiB。
/// 2FAS 和 Authenticator v3 支持口令解密；其余加密格式明确报告“暂不支持”。
public enum OTPImportService {
    public static let maxFileBytes = 16 * 1024 * 1024

    public static func parse(fileURL: URL, password: String? = nil,
                             now: Date = Date()) throws -> OTPImportReport {
        let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey])
        if let size = values?.fileSize, size > maxFileBytes {
            throw OTPImportFileError.fileTooLarge
        }
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            throw OTPImportFileError.unreadable
        }
        return try parse(data: data, password: password, now: now)
    }

    public static func parse(data: Data, password: String? = nil,
                             now: Date = Date()) throws -> OTPImportReport {
        guard data.count <= maxFileBytes else { throw OTPImportFileError.fileTooLarge }
        guard !data.isEmpty else { throw OTPImportFileError.unsupportedFormat }

        let bytes = data.count >= 3 && data[data.startIndex] == 0xEF
            && data[data.startIndex + 1] == 0xBB && data[data.startIndex + 2] == 0xBF
            ? data.dropFirst(3) : data[...]
        guard let text = String(data: Data(bytes), encoding: .utf8) else {
            throw OTPImportFileError.unreadable
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw OTPImportFileError.unsupportedFormat }

        if let root = jsonObject(from: trimmed) {
            return try parseJSON(root, password: password, now: now)
        }
        // 不是 JSON 时，先按 CSV 的表头判断：CSV 里也可能出现 otpauth 链接，
        // 反过来纯文本列表不会以逗号表头开头。
        if let report = try parseCSVIfPresent(trimmed, now: now) {
            return report
        }
        if containsOTPLink(trimmed) {
            return try parseText(trimmed, now: now)
        }
        throw OTPImportFileError.unsupportedFormat
    }

    // MARK: 格式判断

    private static func jsonObject(from text: String) -> [String: Any]? {
        guard let data = text.data(using: .utf8),
              let value = try? JSONSerialization.jsonObject(with: data),
              let object = value as? [String: Any] else { return nil }
        return object
    }

    private static func parseJSON(_ root: [String: Any], password: String?,
                                  now: Date) throws -> OTPImportReport {
        if (root["format"] as? String) == OTPBackupFormat.identifier {
            throw OTPImportFileError.misckitBackup
        }

        if root["header"] is [String: Any], root["version"] != nil,
           let db = root["db"] {
            if db is String {
                throw OTPImportFileError.encryptedUnsupported(.aegis)
            }
            guard let dbObject = db as? [String: Any],
                  dbObject["entries"] is [Any] else {
                throw OTPImportFileError.invalidJSON
            }
            return try parseAegis(dbObject, now: now)
        }

        if root["schemaVersion"] != nil,
           root["services"] is [Any] || root["servicesEncrypted"] != nil {
            if let encrypted = root["servicesEncrypted"] as? String,
               !encrypted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                guard let password, !password.isEmpty else {
                    throw OTPImportFileError.passwordRequired(.twoFAS)
                }
                return try parseTwoFASEncrypted(root, encrypted: encrypted,
                                                password: password, now: now)
            }
            guard root["services"] is [Any] else { throw OTPImportFileError.invalidJSON }
            return try parseTwoFAS(root, now: now)
        }

        if root["items"] is [Any] || (root["encrypted"] as? Bool == true && root["data"] != nil) {
            if boolValue(root["encrypted"]) {
                throw OTPImportFileError.encryptedUnsupported(.bitwarden)
            }
            guard root["items"] is [Any] else { throw OTPImportFileError.invalidJSON }
            return try parseBitwarden(root, now: now)
        }

        if authenticatorKind(root) == .encrypted {
            guard let password, !password.isEmpty else {
                throw OTPImportFileError.passwordRequired(.authenticator)
            }
            return try parseAuthenticatorEncrypted(root, password: password, now: now)
        }
        if authenticatorKind(root) == .plain {
            return try parseAuthenticator(root, now: now)
        }

        throw OTPImportFileError.unsupportedFormat
    }

    private enum AuthenticatorKind: Equatable { case none, plain, encrypted }

    private static func authenticatorKind(_ root: [String: Any]) -> AuthenticatorKind {
        var kind = AuthenticatorKind.none
        for value in root.values {
            guard let item = value as? [String: Any] else { continue }
            switch item["dataType"] as? String {
            case "Key":
                continue
            case "EncOTPStorage":
                return .encrypted
            default:
                if item["secret"] != nil {
                    if boolValue(item["encrypted"]) { return .encrypted }
                    kind = .plain
                }
            }
        }
        return kind
    }

    // MARK: Aegis

    private static func parseAegis(_ db: [String: Any], now: Date) throws -> OTPImportReport {
        var collector = Collector(format: .aegis, now: now)
        for case let entry as [String: Any] in (db["entries"] as? [Any] ?? []) {
            guard let info = entry["info"] as? [String: Any] else {
                collector.skip()
                continue
            }
            collector.addFields(
                kind: stringValue(entry["type"]),
                issuer: stringValue(entry["issuer"]),
                username: stringValue(entry["name"]),
                secret: stringValue(info["secret"]),
                algorithm: stringValue(info["algo"]),
                digits: intValue(info["digits"]),
                period: intValue(info["period"]),
                counter: intValue(info["counter"]).map { UInt64(max(0, $0)) },
                note: stringValue(entry["note"])
            )
        }
        return try collector.report()
    }

    // MARK: 2FAS

    private static func parseTwoFAS(_ root: [String: Any], now: Date) throws -> OTPImportReport {
        try collectTwoFAS(root["services"] as? [Any] ?? [], now: now)
    }

    private static func parseTwoFASEncrypted(_ root: [String: Any], encrypted: String,
                                             password: String,
                                             now: Date) throws -> OTPImportReport {
        let parts = encrypted.split(separator: ":", maxSplits: 2,
                                   omittingEmptySubsequences: false)
        guard parts.count == 3,
              let sealed = OTPImportCrypto.decodeBase64(String(parts[0])),
              let salt = OTPImportCrypto.decodeBase64(String(parts[1])),
              let iv = OTPImportCrypto.decodeBase64(String(parts[2])),
              sealed.count > 16, iv.count == 12 else {
            throw OTPImportFileError.invalidEncryptedFile
        }
        let key = try OTPImportCrypto.pbkdf2SHA256(password: password, salt: salt,
                                                    iterations: 10_000, keyLength: 32)
        let plaintext: Data
        do {
            plaintext = try OTPBackupCrypto.open(ciphertext: Data(sealed.dropLast(16)),
                                                 tag: Data(sealed.suffix(16)),
                                                 nonce: iv, key: key)
        } catch {
            throw OTPImportFileError.wrongPassword
        }
        guard let value = try? JSONSerialization.jsonObject(with: plaintext),
              let services = value as? [Any] else {
            throw OTPImportFileError.invalidEncryptedFile
        }
        return try collectTwoFAS(services, now: now)
    }

    private static func collectTwoFAS(_ services: [Any], now: Date) throws -> OTPImportReport {
        var collector = Collector(format: .twoFAS, now: now)
        let ordered = services.enumerated().sorted { lhs, rhs in
            let lhsOrder = twoFASOrder(lhs.element)
            let rhsOrder = twoFASOrder(rhs.element)
            if lhsOrder != rhsOrder { return lhsOrder < rhsOrder }
            return lhs.offset < rhs.offset
        }
        for (_, value) in ordered {
            guard let service = value as? [String: Any] else {
                collector.skip()
                continue
            }
            let otp = service["otp"] as? [String: Any] ?? [:]
            collector.addFields(
                kind: stringValue(otp["tokenType"]),
                issuer: stringValue(service["name"]),
                username: stringValue(otp["account"]),
                secret: stringValue(service["secret"]),
                algorithm: stringValue(otp["algorithm"]),
                digits: intValue(otp["digits"]),
                period: intValue(otp["period"]),
                counter: intValue(otp["counter"]).map { UInt64(max(0, $0)) }
            )
        }
        return try collector.report()
    }

    private static func twoFASOrder(_ value: Any) -> Int {
        guard let service = value as? [String: Any],
              let order = service["order"] as? [String: Any] else { return Int.max }
        return intValue(order["position"]) ?? Int.max
    }

    // MARK: Bitwarden

    private static func parseBitwarden(_ root: [String: Any], now: Date) throws -> OTPImportReport {
        var collector = Collector(format: .bitwarden, now: now)
        for case let item as [String: Any] in (root["items"] as? [Any] ?? []) {
            guard let login = item["login"] as? [String: Any] else { continue }
            let totp = stringValue(login["totp"])
            guard !totp.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            collector.addLink(totp,
                              fallbackIssuer: stringValue(item["name"]),
                              fallbackAccount: stringValue(login["username"]))
        }
        return try collector.report()
    }

    // MARK: Authenticator

    private static func parseAuthenticator(_ root: [String: Any], now: Date) throws -> OTPImportReport {
        var collector = Collector(format: .authenticator, now: now)
        var items: [(index: Int, item: [String: Any])] = []
        for value in root.values {
            guard let item = value as? [String: Any], item["secret"] != nil else { continue }
            guard (item["dataType"] as? String) != "Key" else { continue }
            items.append((intValue(item["index"]) ?? Int.max, item))
        }
        // Authenticator 的根是 UUID 字典，顺序本身不稳定；按文件里的 index 排，
        // 没有 index 的再按名称排，保证每次导入后的列表顺序一致。
        items.sort {
            if $0.index != $1.index { return $0.index < $1.index }
            let lhs = stringValue($0.item["issuer"]) + "\u{0}" + stringValue($0.item["account"])
            let rhs = stringValue($1.item["issuer"]) + "\u{0}" + stringValue($1.item["account"])
            return lhs.localizedStandardCompare(rhs) == .orderedAscending
        }
        for (_, item) in items {
            addAuthenticatorFields(item, to: &collector)
        }
        return try collector.report()
    }

    private struct AuthenticatorKey {
        let salt: String
        let verification: String
    }

    private static func parseAuthenticatorEncrypted(_ root: [String: Any], password: String,
                                                   now: Date) throws -> OTPImportReport {
        var keys: [String: AuthenticatorKey] = [:]
        var plain: [(index: Int, item: [String: Any])] = []
        var encrypted: [(index: Int, key: String, item: [String: Any])] = []

        for (key, value) in root {
            guard let item = value as? [String: Any] else { continue }
            switch item["dataType"] as? String {
            case "Key":
                guard let id = stringValue(item["id"]).nonEmpty,
                      let salt = stringValue(item["salt"]).nonEmpty,
                      let hash = stringValue(item["hash"]).nonEmpty else { continue }
                keys[id] = AuthenticatorKey(salt: salt, verification: hash)
            case "EncOTPStorage":
                encrypted.append((intValue(item["index"]) ?? Int.max, key, item))
            default:
                if item["secret"] != nil {
                    plain.append((intValue(item["index"]) ?? Int.max, item))
                }
            }
        }

        guard !keys.isEmpty else { throw OTPImportFileError.invalidEncryptedFile }
        let encryptedSorted = encrypted.sorted {
            if $0.index != $1.index { return $0.index < $1.index }
            return $0.key.localizedStandardCompare($1.key) == .orderedAscending
        }
        var keyIDs: [String] = []
        for (_, _, item) in encryptedSorted {
            let id = stringValue(item["keyId"])
            if !id.isEmpty, !keyIDs.contains(id) { keyIDs.append(id) }
        }
        guard !keyIDs.isEmpty, keyIDs.count <= 16 else {
            throw OTPImportFileError.invalidEncryptedFile
        }

        var unlocked: [String: String] = [:]
        for id in keyIDs {
            guard let key = keys[id] else { throw OTPImportFileError.invalidEncryptedFile }
            let candidate = try OTPImportCrypto.possibleHash(password: password, salt: key.salt)
            guard try OTPImportCrypto.verifyPHC(candidate: candidate,
                                                 encoded: key.verification,
                                                 password: candidate) else {
                throw OTPImportFileError.wrongPassword
            }
            unlocked[id] = candidate
        }

        var collector = Collector(format: .authenticator, now: now)
        for (_, item) in plain.sorted(by: { $0.index < $1.index }) {
            addAuthenticatorFields(item, to: &collector)
        }

        var failed = 0
        for (_, _, item) in encryptedSorted {
            guard let id = stringValue(item["keyId"]).nonEmpty,
                  let passphrase = unlocked[id],
                  let ciphertext = stringValue(item["data"]).nonEmpty else {
                failed += 1
                continue
            }
            do {
                let plaintext = try OTPImportCrypto.cryptojsDecrypt(ciphertext,
                                                                   passphrase: passphrase)
                guard let value = try? JSONSerialization.jsonObject(with: plaintext),
                      let object = value as? [String: Any] else {
                    failed += 1
                    continue
                }
                addAuthenticatorFields(object, to: &collector)
            } catch {
                failed += 1
            }
        }

        if collector.entries.isEmpty, failed > 0 {
            throw OTPImportFileError.invalidEncryptedFile
        }
        return try collector.report()
    }

    private static func addAuthenticatorFields(_ item: [String: Any], to collector: inout Collector) {
        collector.addFields(
            kind: stringValue(item["type"]),
            issuer: stringValue(item["issuer"]),
            username: stringValue(item["account"]),
            secret: stringValue(item["secret"]),
            algorithm: stringValue(item["algorithm"]),
            digits: intValue(item["digits"]),
            period: intValue(item["period"]),
            counter: intValue(item["counter"]).map { UInt64(max(0, $0)) }
        )
    }

    // MARK: 纯文本

    private static func containsOTPLink(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("otpauth://")
            || lower.contains("otpauth-migration://")
            || lower.contains("steam://")
    }

    private static func parseText(_ text: String, now: Date) throws -> OTPImportReport {
        var collector = Collector(format: .otpauthText, now: now)
        let parsed = OtpAuthURI.parseBatchDetailed(text, now: now)
        for entry in parsed.entries { collector.append(entry) }
        collector.failures.append(contentsOf: parsed.failures)

        // `steam://SECRET` 是密码管理器常见的 Steam Guard 形态；OtpAuthURI 只管 otpauth，
        // 这里补上这一种，避免 Bitwarden/纯文本导入时漏掉 Steam。
        for line in text.lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.lowercased().hasPrefix("steam://") else { continue }
            let raw = String(trimmed.dropFirst("steam://".count))
            collector.addFields(kind: "steam", issuer: "Steam", username: "", secret: raw,
                                algorithm: "", digits: nil, period: nil, counter: nil)
        }
        return try collector.report()
    }
}

// MARK: - Collector

struct Collector {
    let format: OTPImportFormat
    let now: Date
    var entries: [OTPEntry] = []
    var failures: [OTPFailure] = []
    var skipped = 0
    private var anonymousCount = 0

    init(format: OTPImportFormat, now: Date) {
        self.format = format
        self.now = now
    }

    mutating func append(_ entry: OTPEntry) {
        entries.append(entry)
    }

    mutating func skip() {
        skipped += 1
    }

    mutating func addFields(kind: String, issuer: String, username: String,
                            secret: String, algorithm: String, digits: Int?,
                            period: Int?, counter: UInt64?, note: String = "") {
        let type = normalizedKind(kind)
        guard let type else {
            skip()
            return
        }
        let cleanedSecret = OTPCanonical.cleanText(secret)
        guard let key = Base32.decode(cleanedSecret), !key.isEmpty else {
            skip()
            return
        }

        let parameters: (OTPAlgorithm, Int, Int)
        if let fixed = type.fixedParameters {
            parameters = (fixed.algorithm, fixed.digits, fixed.period)
        } else {
            let algorithmName = algorithm.uppercased().replacingOccurrences(of: "-", with: "")
            let parsedAlgorithm: OTPAlgorithm
            if algorithmName.isEmpty || algorithmName == "1" {
                parsedAlgorithm = .sha1
            } else if algorithmName == "2" {
                parsedAlgorithm = .sha256
            } else if algorithmName == "3" {
                parsedAlgorithm = .sha512
            } else if let value = OTPAlgorithm(name: algorithmName) {
                parsedAlgorithm = value
            } else {
                skip()
                return
            }
            let parsedDigits = digits ?? 6
            guard parsedDigits == 6 || parsedDigits == 8 else {
                skip()
                return
            }
            let parsedPeriod = period ?? 30
            guard parsedPeriod > 0 else {
                skip()
                return
            }
            parameters = (parsedAlgorithm, parsedDigits, parsedPeriod)
        }

        let cleanedIssuer = OTPCanonical.cleanText(issuer)
        let cleanedAccount = OTPCanonical.strippingIssuerPrefix(
            OTPCanonical.cleanText(username), issuer: cleanedIssuer)
        let fallback: String
        if cleanedIssuer.isEmpty && cleanedAccount.isEmpty {
            anonymousCount += 1
            fallback = L10n.OTP.accountFallback(anonymousCount)
        } else {
            fallback = ""
        }
        let account = OTPAccount(
            kind: type,
            issuer: cleanedIssuer,
            account: cleanedAccount.isEmpty ? fallback : cleanedAccount,
            algorithm: parameters.0,
            digits: parameters.1,
            period: parameters.2,
            counter: type == .hotp ? (counter ?? 0) : 0,
            keychainAccount: UUID().uuidString,
            addedAt: now,
            note: OTPManualEntry.normalizedNote(note.isEmpty ? nil : note)
        )
        entries.append(OTPEntry(account: account, secret: key))
    }

    mutating func addLink(_ link: String, fallbackIssuer: String, fallbackAccount: String) {
        let trimmed = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let lower = trimmed.lowercased()
        if !lower.contains("://") {
            addFields(kind: "totp", issuer: fallbackIssuer, username: fallbackAccount,
                      secret: trimmed, algorithm: "", digits: nil, period: nil, counter: nil)
            return
        }
        if lower.hasPrefix("steam://") {
            let raw = String(trimmed.dropFirst("steam://".count))
            addFields(kind: "steam", issuer: fallbackIssuer.isEmpty ? "Steam" : fallbackIssuer,
                      username: fallbackAccount, secret: raw, algorithm: "", digits: nil,
                      period: nil, counter: nil)
            return
        }
        guard lower.hasPrefix("otpauth://") else {
            skip()
            return
        }
        switch OtpAuthURI.parse(trimmed, now: now) {
        case .success(let entry):
            var account = entry.account
            if account.issuer.trimmingCharacters(in: .whitespaces).isEmpty {
                account.issuer = OTPCanonical.cleanText(fallbackIssuer)
            }
            if account.account.trimmingCharacters(in: .whitespaces).isEmpty {
                account.account = OTPCanonical.strippingIssuerPrefix(
                    OTPCanonical.cleanText(fallbackAccount), issuer: account.issuer)
            }
            entries.append(OTPEntry(account: account, secret: entry.secret))
        case .failure:
            skip()
        }
    }

    func report() throws -> OTPImportReport {
        if entries.isEmpty {
            throw OTPImportFileError.noSupportedAccounts(format)
        }
        return OTPImportReport(format: format, entries: entries,
                               failures: failures, skipped: skipped)
    }
}

func normalizedKind(_ raw: String) -> OTPKind? {
    switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
    case "", "totp", "1": return .totp
    case "hotp", "2": return .hotp
    case "steam", "4": return .steam
    case "battle", "battle.net", "battlenet", "3": return .battle
    default: return nil
    }
}

func stringValue(_ value: Any?) -> String {
    switch value {
    case let string as String: return string
    case let number as NSNumber: return number.stringValue
    default: return ""
    }
}

func intValue(_ value: Any?) -> Int? {
    switch value {
    case let number as NSNumber: return number.intValue
    case let string as String: return Int(string.trimmingCharacters(in: .whitespaces))
    default: return nil
    }
}

func boolValue(_ value: Any?) -> Bool {
    switch value {
    case let bool as Bool: return bool
    case let number as NSNumber: return number.doubleValue != 0
    case let string as String:
        return ["true", "1", "yes"].contains(string.trimmingCharacters(in: .whitespaces).lowercased())
    default: return false
    }
}

extension String {
    var lines: [Substring] {
        split(whereSeparator: \.isNewline)
    }
}

private extension String {
    var nonEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
