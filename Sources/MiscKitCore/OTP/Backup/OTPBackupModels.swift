import Foundation

/// 备份文件格式的唯一版本真源。版本号只允许加法演进：
/// 未知版本一律拒绝，避免老客户端用不认识的布局“猜”着解。
public enum OTPBackupFormat {
    public static let identifier = "misckit.otp.backup"
    public static let version = 1
    public static let payloadSchema = 1

    /// 16 MiB。OTP 账户的 JSON 远小于这个上限；超过就当成异常文件，尽早拒绝。
    public static let maxFileBytes = 16 * 1024 * 1024
    public static let minSaltBytes = 16
    public static let maxSaltBytes = 64
    public static let nonceBytes = 12
    public static let tagBytes = 16
    public static let keyBytes = 32

    /// 读取时允许的 KDF 上限。写入固定用推荐参数；读取放宽一点是为了兼容未来参数，
    /// 但仍然卡住“一个文件把内存吃光”的路径。
    public static let maxTimeCost: UInt32 = 10
    public static let maxMemoryKiB: UInt32 = 256 * 1024
    public static let maxParallelism: UInt32 = 4
}

public enum OTPBackupKDF: String, Codable, Sendable, Equatable {
    /// 本机快照：32 字节随机密钥在 Keychain，文件本身不带 salt/KDF 参数。
    case keychain
    /// 可拷走的导出文件：用户口令 + Argon2id 派生密钥。
    case argon2id
}

public struct OTPBackupKDFParameters: Codable, Sendable, Equatable {
    /// 迭代次数。
    public var timeCost: UInt32
    /// 内存成本，单位 KiB。
    public var memoryKiB: UInt32
    /// 并行度。参考实现以 ref 版编译，p > 1 也只是串行执行。
    public var parallelism: UInt32

    public init(timeCost: UInt32, memoryKiB: UInt32, parallelism: UInt32) {
        self.timeCost = timeCost
        self.memoryKiB = memoryKiB
        self.parallelism = parallelism
    }

    /// 写入时的推荐参数：3 次、64 MiB、1 路。
    public static let recommended = OTPBackupKDFParameters(timeCost: 3, memoryKiB: 64 * 1024, parallelism: 1)
}

/// 文件头。只放非敏感信息：账户名、备注、密钥全在密文里。
/// 文件头需要先读出来才知道用哪种 KDF，所以不能把 KDF 参数也塞进密文。
public struct OTPBackupEnvelope: Codable, Sendable, Equatable {
    public var format: String
    public var version: Int
    public var payloadSchema: Int
    public var kdf: OTPBackupKDF
    public var kdfParameters: OTPBackupKDFParameters?
    public var salt: Data?
    public var nonce: Data
    public var tag: Data
    public var ciphertext: Data
    public var createdAt: Date
    /// 本地快照用来判断“这份文件是不是比上次新”；导出文件固定为 0。
    public var revision: Int

    public init(kdf: OTPBackupKDF, kdfParameters: OTPBackupKDFParameters?, salt: Data?,
                nonce: Data, tag: Data, ciphertext: Data, createdAt: Date = Date(),
                revision: Int = 0) {
        self.format = OTPBackupFormat.identifier
        self.version = OTPBackupFormat.version
        self.payloadSchema = OTPBackupFormat.payloadSchema
        self.kdf = kdf
        self.kdfParameters = kdfParameters
        self.salt = salt
        self.nonce = nonce
        self.tag = tag
        self.ciphertext = ciphertext
        self.createdAt = createdAt
        self.revision = revision
    }
}

/// 一条备份账户。`account` 带完整元数据（含回收站时间），`secretBase32` 是密钥。
/// 恢复时一定会换新的 Keychain account 名，不能把备份里的 `keychainAccount` 当成身份。
public struct OTPBackupAccount: Codable, Sendable, Equatable {
    public var account: OTPAccount
    public var secretBase32: String

    public init(account: OTPAccount, secretBase32: String) {
        self.account = account
        self.secretBase32 = secretBase32
    }

    public var deduplicationKey: String? {
        guard let secret = Base32.decode(secretBase32) else { return nil }
        return account.deduplicationKey(secret: secret)
    }

    public var secretData: Data? { Base32.decode(secretBase32) }

    public var isValid: Bool {
        !secretBase32.isEmpty && Base32.decode(secretBase32) != nil
    }
}

/// 备份正文。不要把热键、Hosts、文件索引、界面设置或 Sparkle 状态放进来：
/// 这些要么不是秘密，要么与 OTP 无关，混进来只会扩大泄露面与兼容负担。
public struct OTPBackupPayload: Codable, Sendable, Equatable {
    public var schema: Int
    public var createdAt: Date
    public var deviceName: String?
    public var driftOffset: TimeInterval
    public var accounts: [OTPBackupAccount]
    public var trashed: [OTPBackupAccount]

    public init(createdAt: Date = Date(), deviceName: String? = nil,
                driftOffset: TimeInterval = 0, accounts: [OTPBackupAccount] = [],
                trashed: [OTPBackupAccount] = []) {
        self.schema = OTPBackupFormat.payloadSchema
        self.createdAt = createdAt
        self.deviceName = deviceName
        self.driftOffset = driftOffset
        self.accounts = accounts
        self.trashed = trashed
    }

    public var accountCount: Int { accounts.count }
    public var trashedCount: Int { trashed.count }
    public var isEmpty: Bool { accounts.isEmpty && trashed.isEmpty }
}

/// 恢复预览。新增/重复/冲突分开报，用户先看再决定，不搞“选个文件就直接合并”。
public struct OTPBackupMergePlan: Sendable, Equatable {
    public var newAccounts: [OTPBackupAccount]
    public var duplicateLabels: [String]
    public var conflicts: [OTPBackupConflict]

    public init(newAccounts: [OTPBackupAccount] = [], duplicateLabels: [String] = [],
                conflicts: [OTPBackupConflict] = []) {
        self.newAccounts = newAccounts
        self.duplicateLabels = duplicateLabels
        self.conflicts = conflicts
    }

    public var isEmpty: Bool {
        newAccounts.isEmpty && duplicateLabels.isEmpty && conflicts.isEmpty
    }
}

public struct OTPBackupConflict: Identifiable, Sendable, Equatable {
    public var incoming: OTPBackupAccount
    public var existing: OTPAccount
    public var existingIsTrashed: Bool

    public var id: UUID { incoming.account.id }
    public var label: String { incoming.account.displayName }

    public init(incoming: OTPBackupAccount, existing: OTPAccount, existingIsTrashed: Bool) {
        self.incoming = incoming
        self.existing = existing
        self.existingIsTrashed = existingIsTrashed
    }
}

public struct OTPBackupRestorePreview: Sendable, Equatable {
    public var createdAt: Date
    public var deviceName: String?
    public var driftOffset: TimeInterval
    public var active: OTPBackupMergePlan
    public var trash: OTPBackupMergePlan

    public init(createdAt: Date, deviceName: String?, driftOffset: TimeInterval,
                active: OTPBackupMergePlan, trash: OTPBackupMergePlan) {
        self.createdAt = createdAt
        self.deviceName = deviceName
        self.driftOffset = driftOffset
        self.active = active
        self.trash = trash
    }
}

public enum OTPBackupConflictChoice: String, Sendable, Equatable {
    case keepLocal
    case useBackup
}

public struct OTPBackupRestoreOutcome: Sendable, Equatable {
    public var addedActive: Int
    public var addedTrash: Int
    public var replaced: Int
    public var keptLocal: Int
    public var skippedDuplicates: Int
    public var driftApplied: Bool
    public var failure: String?

    public init(addedActive: Int = 0, addedTrash: Int = 0, replaced: Int = 0,
                keptLocal: Int = 0, skippedDuplicates: Int = 0, driftApplied: Bool = false,
                failure: String? = nil) {
        self.addedActive = addedActive
        self.addedTrash = addedTrash
        self.replaced = replaced
        self.keptLocal = keptLocal
        self.skippedDuplicates = skippedDuplicates
        self.driftApplied = driftApplied
        self.failure = failure
    }

    public var succeeded: Bool { failure == nil }
}

public enum OTPBackupError: Error, Equatable, LocalizedError {
    case unsupportedFormat
    case invalidKDFParameters
    case invalidEnvelope
    case fileTooLarge
    case keychainKeyMissing
    case keychainKeyWriteFailed
    case keyDerivationFailed
    case encryptionFailed
    /// AES-GCM 认证失败：口令错与文件被篡改在密码学上不可区分。
    case authenticationFailed
    /// 解密成功但 JSON/结构不合法，说明文件本身坏了而不是口令错。
    case corruptPayload
    case invalidPassword
    case passwordTooWeak
    case unsupportedPasswordCharacter
    case invalidSecret
    case writeFailed
    case restoreFailed
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .unsupportedFormat:
            return L10n.OTP.Backup.errorUnsupportedFormat
        case .invalidKDFParameters:
            return L10n.OTP.Backup.errorInvalidKDF
        case .invalidEnvelope:
            return L10n.OTP.Backup.errorInvalidFile
        case .fileTooLarge:
            return L10n.OTP.Backup.errorTooLarge
        case .keychainKeyMissing:
            return L10n.OTP.Backup.errorKeyMissing
        case .keychainKeyWriteFailed:
            return L10n.OTP.Backup.errorKeyWriteFailed
        case .keyDerivationFailed:
            return L10n.OTP.Backup.errorKDFFailed
        case .encryptionFailed:
            return L10n.OTP.Backup.errorEncryptFailed
        case .authenticationFailed:
            return L10n.OTP.Backup.errorAuthentication
        case .corruptPayload:
            return L10n.OTP.Backup.errorCorrupt
        case .invalidPassword:
            return L10n.OTP.Backup.errorPassword
        case .passwordTooWeak:
            return L10n.OTP.Backup.errorPasswordWeak
        case .unsupportedPasswordCharacter:
            return L10n.OTP.Backup.errorPasswordCharacter
        case .invalidSecret:
            return L10n.OTP.Backup.errorSecret
        case .writeFailed:
            return L10n.OTP.Backup.errorWrite
        case .restoreFailed:
            return L10n.OTP.Backup.errorRestore
        case .cancelled:
            return L10n.OTP.Backup.errorCancelled
        }
    }
}
