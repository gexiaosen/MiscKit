import Foundation

/// 外部验证器备份的格式。明文全部支持；2FAS 与 Authenticator v3 的加密格式
/// 在用户输入导出时的口令后于内存中解密，Aegis/Bitwarden 加密格式明确拒绝。
public enum OTPImportFormat: String, Sendable, Equatable, CaseIterable {
    case aegis = "Aegis"
    case twoFAS = "2FAS"
    case bitwarden = "Bitwarden"
    case authenticator = "Authenticator"
    case csv = "CSV"
    case otpauthText = "otpauth"

    /// 展示名用品牌原名，不做翻译：用户在源应用里看到的就是这几个词。
    public var displayName: String { rawValue }
}

/// 一次文件导入的结果。`skipped` 只表示“格式认得、但不支持或无效”的条目，
/// 与真正的解析失败分开；两者都不含密钥原文。
public struct OTPImportReport: Sendable, Equatable {
    public var format: OTPImportFormat
    public var entries: [OTPEntry]
    public var failures: [OTPFailure]
    public var skipped: Int

    public init(format: OTPImportFormat, entries: [OTPEntry] = [],
                failures: [OTPFailure] = [], skipped: Int = 0) {
        self.format = format
        self.entries = entries
        self.failures = failures
        self.skipped = skipped
    }

    public var totalSeen: Int { entries.count + failures.count + skipped }
}

public enum OTPImportFileError: LocalizedError, Equatable {
    case fileTooLarge
    case unreadable
    case unsupportedFormat
    case passwordRequired(OTPImportFormat)
    case encryptedUnsupported(OTPImportFormat)
    case wrongPassword
    case invalidEncryptedFile
    case misckitBackup
    case invalidJSON
    case invalidCSV
    case noSupportedAccounts(OTPImportFormat)

    public var errorDescription: String? {
        switch self {
        case .fileTooLarge: return L10n.OTP.Import.File.tooLarge
        case .unreadable: return L10n.OTP.Import.File.unreadable
        case .unsupportedFormat: return L10n.OTP.Import.File.unsupported
        case .passwordRequired(let format):
            return L10n.OTP.Import.File.passwordRequired(format.displayName)
        case .encryptedUnsupported(let format):
            return L10n.OTP.Import.File.encryptedUnsupported(format.displayName)
        case .wrongPassword: return L10n.OTP.Import.File.wrongPassword
        case .invalidEncryptedFile: return L10n.OTP.Import.File.invalidEncrypted
        case .misckitBackup: return L10n.OTP.Import.File.misckitBackup
        case .invalidJSON: return L10n.OTP.Import.File.invalidJSON
        case .invalidCSV: return L10n.OTP.Import.File.invalidCSV
        case .noSupportedAccounts(let format):
            return L10n.OTP.Import.File.noAccounts(format.displayName)
        }
    }
}
