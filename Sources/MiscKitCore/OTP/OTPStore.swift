import Foundation
import Observation

/// OTP 账户的唯一真相：元数据在功能自己的目录 `OTP/`（`accounts.json` + `settings.json`），
/// 密钥在 `SecretStoring`（Keychain service 不变）。两者必须同生共死，所以所有写入都走这里，
/// 视图不许自己碰钥匙串。旧版存在标准 `UserDefaults` 的 `otp.accounts.v1` / `otp.driftOffset.v1`
/// 首次加载时一次性迁入并删除旧键。
@MainActor
@Observable
public final class OTPStore {
    private static let metadataKey = "otp.accounts.v1"
    private static let offsetKey = "otp.driftOffset.v1"
    /// 自动快照开关：沿用旧键名迁入 `OTP/settings.json`（FeatureSettings 按原键名落盘）。
    private static let backupEnabledKey = "settings.otpBackupEnabled"

    private let settings: FeatureSettings
    private let metadataBlob: FeatureBlob
    private let secrets: SecretStoring

    public private(set) var accounts: [OTPAccount] = []
    /// 回收站：已删除但仍在 30 天保留期内。密钥仍在 Keychain，恢复不需要重新输入。
    public private(set) var trashed: [OTPAccount] = []
    /// 用户手动校准的时间偏移（秒）。正数=本机时钟慢了，需要往前拨。
    public var driftOffset: TimeInterval {
        didSet {
            settings.set(Self.offsetKey, double: driftOffset)
            onBackupNeeded?()
        }
    }
    /// 本地自动加密快照。默认开启：日常无感，只在本机防误删/导入事故。
    /// 换机与灾备仍走手动口令导出，不把这份快照当成可带走的备份。
    public var backupEnabled: Bool {
        didSet { settings.set(Self.backupEnabledKey, bool: backupEnabled) }
    }
    public var lastError: String?
    /// 账户或漂移发生变化时的通知。备份调度器挂在这里做 2 秒防抖；
    /// 不直接把备份逻辑塞进 OTPStore，避免单测和出码路径被文件 IO 拖住。
    public var onBackupNeeded: (@MainActor () -> Void)?

    /// iCloud 钥匙串没开时为 false：码照样能出，但不会同步到其他设备。
    public var synchronizesToCloud: Bool { secrets.synchronizesToCloud }

    public static let shared = OTPStore(
        storage: FeatureStorage.standard(for: .otp, legacyDirectoryName: "OTP"),
        legacyDefaults: .standard,
        secrets: KeychainSecretStore(service: KeychainSecretStore.serviceForCurrentBundle))

    /// 生产与测试的统一注入点：数据落 `storage.directory`（生产统一为 `Features/otp/`，旧 `OTP/` 首次访问时迁入并保留）；
    /// 传入 `legacyDefaults` 时把旧键一次性迁入。
    public init(storage: FeatureStorage, legacyDefaults: UserDefaults? = nil, secrets: SecretStoring) {
        let blob = FeatureBlob(fileURL: storage.file("accounts.json"))
        let settings = storage.settings()
        if let legacyDefaults {
            settings.migrateLegacy(defaults: legacyDefaults,
                                   keys: [Self.offsetKey, Self.backupEnabledKey])
            blob.migrateLegacyData(defaults: legacyDefaults, key: Self.metadataKey)
        }
        self.metadataBlob = blob
        self.settings = settings
        self.secrets = secrets
        self.driftOffset = settings.double(Self.offsetKey, default: 0)
        self.backupEnabled = settings.bool(Self.backupEnabledKey, default: true)
        reload()
    }

    public func reload() {
        guard let data = metadataBlob.load(),
              let decoded = try? JSONDecoder().decode([OTPAccount].self, from: data) else {
            accounts = []
            trashed = []
            return
        }
        accounts = decoded
            .filter { $0.deletedAt == nil }
            .sorted {
                if $0.sortIndex != $1.sortIndex { return $0.sortIndex < $1.sortIndex }
                return $0.addedAt < $1.addedAt
            }
        trashed = decoded
            .filter { $0.deletedAt != nil }
            .sorted { ($0.deletedAt ?? .distantPast) > ($1.deletedAt ?? .distantPast) }
    }

    /// 当前所有账户（含回收站），只给清理孤儿、备份这类需要完整集合的地方用。
    public var allAccounts: [OTPAccount] { accounts + trashed }

    // MARK: 写入

    public enum AddOutcome: Equatable, Sendable {
        case added
        /// 已存在同一条账户（issuer/account/secret/参数全同）。名字只用于提示，不含密钥。
        case duplicate(String)
        case failed(String)
    }

    /// 先落密钥再落元数据：反过来会留下"列表里有名字但密钥没了"的坏条目。
    /// 去重先于写入：重复条目不会在钥匙串里留第二条密钥。
    @discardableResult
    public func addDetailed(_ entry: OTPEntry) -> AddOutcome {
        if let existing = duplicateLabel(for: entry) {
            lastError = nil
            return .duplicate(existing)
        }
        guard secrets.setSecret(entry.secret, for: entry.account.keychainAccount) else {
            let reason = secrets.lastError ?? L10n.OTP.Keychain.writeFailed
            lastError = reason
            return .failed(reason)
        }
        var account = entry.account
        account.sortIndex = (accounts.map(\.sortIndex).max() ?? -1) + 1
        accounts.append(account)
        persist()
        lastError = nil
        return .added
    }

    @discardableResult
    public func add(_ entry: OTPEntry) -> Bool {
        addDetailed(entry) == .added
    }

    /// 同一条账户的判定：issuer / account / secret / 算法 / 位数 / 周期全同。
    /// 只在正常列表里找，回收站里的不参与去重。
    private func duplicateLabel(for entry: OTPEntry) -> String? {
        let key = entry.account.deduplicationKey(secret: entry.secret)
        for account in accounts {
            guard let secret = secrets.secret(for: account.keychainAccount) else { continue }
            if account.deduplicationKey(secret: secret) == key {
                return account.displayName
            }
        }
        return nil
    }

    public struct ImportOutcome: Equatable, Sendable {
        public var added: Int
        public var duplicates: [String]
        public var failures: [OTPFailure]

        public init(added: Int = 0, duplicates: [String] = [], failures: [OTPFailure] = []) {
            self.added = added
            self.duplicates = duplicates
            self.failures = failures
        }
    }

    /// 批量导入。返回成功数、重复条目与失败原因（失败只有账户名 + 为什么，绝不含密钥）。
    public func importEntries(_ entries: [OTPEntry]) -> ImportOutcome {
        var outcome = ImportOutcome()
        for entry in entries {
            switch addDetailed(entry) {
            case .added:
                outcome.added += 1
            case .duplicate(let name):
                outcome.duplicates.append(name)
            case .failed(let reason):
                outcome.failures.append(OTPFailure(label: entry.account.displayName,
                                                   reason: reason))
            }
        }
        return outcome
    }

    public func importText(_ text: String) -> ImportOutcome {
        let (entries, bad) = OtpAuthURI.parseBatch(text)
        var outcome = importEntries(entries)
        outcome.failures.append(contentsOf: bad)
        return outcome
    }

    public enum DeleteOutcome: Equatable, Sendable {
        case deleted
        case secretMissing
        case failed
    }

    /// 彻底删除：先区分"删掉了 / 本来就没找到 / 真的删失败"，只在删掉时立即动元数据。
    /// "本来就没找到"交给调用方决定要不要进一步从列表清理。
    @discardableResult
    public func deleteWithStatus(_ account: OTPAccount) -> DeleteOutcome {
        switch secrets.removeSecretWithStatus(for: account.keychainAccount) {
        case .removed:
            removeMetadata(id: account.id)
            lastError = nil
            return .deleted
        case .notFound:
            lastError = L10n.OTP.Keychain.deleteFailed
            return .secretMissing
        case .failed:
            lastError = secrets.lastError ?? L10n.OTP.Keychain.deleteFailed
            return .failed
        }
    }

    /// 彻底删除：密钥删干净才动元数据，避免留下没人引用的孤儿密钥。
    public func delete(_ account: OTPAccount) -> Bool {
        deleteWithStatus(account) == .deleted
    }

    /// 用户点“删除”的入口：只打回收站标记，密钥继续留在 Keychain，30 天内可恢复。
    /// 真正的密钥删除由 `purgeExpired` / `emptyTrash` / 回收站里的“立即删除”执行。
    @discardableResult
    public func trash(_ account: OTPAccount, now: Date = Date()) -> Bool {
        guard let index = accounts.firstIndex(where: { $0.id == account.id }) else { return false }
        var moved = accounts.remove(at: index)
        moved.deletedAt = now
        trashed.insert(moved, at: 0)
        renumber()
        persist()
        lastError = nil
        return true
    }

    /// 从回收站恢复。密钥已经不在（被外部删掉）时拒绝恢复，避免恢复出一个永远出不了码的条目。
    @discardableResult
    public func restore(_ account: OTPAccount) -> Bool {
        guard let index = trashed.firstIndex(where: { $0.id == account.id }) else { return false }
        guard secrets.secret(for: account.keychainAccount) != nil else {
            lastError = L10n.OTP.Keychain.writeFailed
            return false
        }
        var restored = trashed.remove(at: index)
        restored.deletedAt = nil
        restored.sortIndex = (accounts.map(\.sortIndex).max() ?? -1) + 1
        accounts.append(restored)
        persist()
        lastError = nil
        return true
    }

    public struct TrashPurge: Equatable, Sendable {
        public var deleted: [String]
        public var refused: [String]

        public init(deleted: [String] = [], refused: [String] = []) {
            self.deleted = deleted
            self.refused = refused
        }

        public var isEmpty: Bool { deleted.isEmpty && refused.isEmpty }
    }

    /// 30 天到期的条目：密钥删得掉才移出元数据；删不掉的留在回收站，下次再试。
    @discardableResult
    public func purgeExpired(now: Date = Date()) -> TrashPurge {
        purge(OTPTrash.expired(in: trashed, now: now))
    }

    /// 用户确认“清空回收站”：所有条目立即彻底删除。
    @discardableResult
    public func emptyTrash() -> TrashPurge {
        purge(trashed)
    }

    private func purge(_ candidates: [OTPAccount]) -> TrashPurge {
        var result = TrashPurge()
        for account in candidates {
            switch secrets.removeSecretWithStatus(for: account.keychainAccount) {
            case .removed, .notFound:
                removeMetadata(id: account.id)
                result.deleted.append(account.displayName)
            case .failed:
                result.refused.append(account.displayName)
                lastError = secrets.lastError ?? L10n.OTP.Keychain.deleteFailed
            }
        }
        if !result.deleted.isEmpty { persist() }
        return result
    }

    /// 仅当密钥已确认不在钥匙串时，由用户二次确认后从列表中移除坏元数据。
    public func removeFromListIfSecretMissing(_ account: OTPAccount) {
        removeMetadata(id: account.id)
        lastError = nil
    }

    private func removeMetadata(id: UUID) {
        accounts.removeAll { $0.id == id }
        trashed.removeAll { $0.id == id }
        renumber()
        persist()
    }

    public func move(_ id: UUID, to index: Int) {
        guard let from = accounts.firstIndex(where: { $0.id == id }) else { return }
        let clamped = min(max(index, 0), accounts.count - 1)
        accounts.insert(accounts.remove(at: from), at: clamped)
        renumber()
        persist()
    }

    /// 把某条挪到另一条前面（拖拽落点用这个，视图不必自己算下标）。
    /// 搜索态下别调：可见列表是过滤后的，下标对不上全量顺序。
    public func move(_ id: UUID, before targetID: UUID) {
        guard id != targetID,
              let from = accounts.firstIndex(where: { $0.id == id }),
              let target = accounts.firstIndex(where: { $0.id == targetID }) else { return }
        var next = accounts
        let moved = next.remove(at: from)
        let insertAt = from < target ? target - 1 : target
        next.insert(moved, at: min(max(insertAt, 0), next.count))
        accounts = next
        renumber()
        persist()
    }

    /// 只动元数据，不碰钥匙串。空白归一成 nil，避免 "" 与 nil 两种"没备注"。
    public func updateNote(_ text: String?, for id: UUID) {
        guard let index = accounts.firstIndex(where: { $0.id == id }) else { return }
        accounts[index].note = OTPManualEntry.normalizedNote(text)
        persist()
    }

    private func renumber() {
        for index in accounts.indices { accounts[index].sortIndex = index }
    }

    private func persist() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if let data = try? encoder.encode(accounts + trashed) {
            metadataBlob.save(data)
        }
        onBackupNeeded?()
    }

    // MARK: 出码

    public func secret(for account: OTPAccount) -> Data? {
        secrets.secret(for: account.keychainAccount)
    }

    /// 面板每次打开时调一次：只在上一轮读取被授权挡下时清缓存，给一次重试机会。
    /// 无条件清会让每次打开都重敲一遍所有门；在每秒重算里清就是授权框雪崩。
    public func refreshSecrets() {
        guard secrets.authorizationDenied else { return }
        secrets.invalidateSecretCache()
    }

    /// TOTP / Steam / Battle.net 出码。密钥拿不到时返回 nil（同步未到位 / 被外部删除），不崩也不猜。
    public func code(for account: OTPAccount, date: Date = Date()) -> String? {
        guard let secret = secret(for: account) else { return nil }
        switch account.kind {
        case .totp:
            return TOTP.code(secret: secret, date: date, period: account.effectivePeriod,
                             digits: account.effectiveDigits,
                             algorithm: account.effectiveAlgorithm,
                             offset: driftOffset)
        case .steam:
            return SteamGuard.code(secret: secret, date: date,
                                   period: account.effectivePeriod, offset: driftOffset)
        case .battle:
            return TOTP.code(secret: secret, date: date, period: account.effectivePeriod,
                             digits: account.effectiveDigits, algorithm: account.effectiveAlgorithm,
                             offset: driftOffset)
        case .hotp:
            return HOTP.code(secret: secret, counter: account.counter,
                             digits: account.effectiveDigits,
                             algorithm: account.effectiveAlgorithm)
        }
    }

    public func secondsRemaining(for account: OTPAccount, date: Date = Date()) -> Int? {
        guard account.kind.isTimeBased, account.effectivePeriod > 0 else { return nil }
        return TOTP.secondsRemaining(date: date, period: account.effectivePeriod,
                                     offset: driftOffset)
    }

    /// HOTP 用一次推进一次计数器并落盘，重启后不会重复出同一个码。
    public func advanceCounter(_ account: OTPAccount) {
        guard let index = accounts.firstIndex(where: { $0.id == account.id }),
        accounts[index].kind == .hotp else { return }
        accounts[index].counter += 1
        persist()
    }

    // MARK: 备份与恢复

    /// 生成备份正文。任何一条账户密钥拿不到都直接失败：
    /// 宁可这次不备份，也不能写出一份“看起来完整、恢复时少几条”的快照。
    public func makeBackupPayload(now: Date = Date(),
                                  deviceName: String? = nil) throws -> OTPBackupPayload {
        func backup(_ account: OTPAccount) throws -> OTPBackupAccount {
            guard let secret = secret(for: account) else {
                throw OTPBackupError.keychainKeyMissing
            }
            return OTPBackupAccount(account: account, secretBase32: Base32.encode(secret))
        }
        let active = try accounts.map(backup)
        let deleted = try trashed.map(backup)
        return OTPBackupPayload(createdAt: now,
                                deviceName: deviceName ?? Host.current().localizedName,
                                driftOffset: driftOffset,
                                accounts: active, trashed: deleted)
    }

    /// 只看不写：把备份按去重键与当前账户对齐，得到“新增 / 重复 / 冲突”三组。
    /// 重复与冲突都要拿当前密钥仓里的 secret 才能判断，密钥缺失的本地条目跳过。
    public func previewRestore(_ payload: OTPBackupPayload) -> OTPBackupRestorePreview {
        func labelKey(_ account: OTPAccount) -> String {
            [OTPCanonical.cleanText(account.issuer).lowercased(),
             OTPCanonical.cleanText(account.account).lowercased()].joined(separator: "|")
        }

        func plan(incoming: [OTPBackupAccount], existing: [OTPAccount],
                  categoryTrashed: Bool) -> OTPBackupMergePlan {
            var result = OTPBackupMergePlan()
            let existingSecrets = existing.compactMap { account -> (OTPAccount, Data)? in
                guard let secret = secret(for: account) else { return nil }
                return (account, secret)
            }
            for item in incoming {
                guard let secret = item.secretData else {
                    result.conflicts.append(OTPBackupConflict(incoming: item,
                                                              existing: item.account,
                                                              existingIsTrashed: categoryTrashed))
                    continue
                }
                let incomingKey = item.account.deduplicationKey(secret: secret)
                if existingSecrets.contains(where: { $0.0.deduplicationKey(secret: $0.1) == incomingKey }) {
                    result.duplicateLabels.append(item.account.displayName)
                    continue
                }
                if let match = existingSecrets.first(where: { labelKey($0.0) == labelKey(item.account) }) {
                    result.conflicts.append(OTPBackupConflict(incoming: item,
                                                              existing: match.0,
                                                              existingIsTrashed: categoryTrashed))
                    continue
                }
                result.newAccounts.append(item)
            }
            return result
        }

        // 回收站条目如果和正常条目同 secret，恢复成回收站没有意义，直接算重复。
        let activePlan = plan(incoming: payload.accounts, existing: accounts, categoryTrashed: false)
        var trashPlan = plan(incoming: payload.trashed, existing: trashed, categoryTrashed: true)
        let activeKeys = accounts.compactMap { account -> String? in
            guard let secret = secret(for: account) else { return nil }
            return account.deduplicationKey(secret: secret)
        }
        let activeDuplicates = trashPlan.newAccounts.filter { item in
            guard let secret = item.secretData else { return false }
            return activeKeys.contains(item.account.deduplicationKey(secret: secret))
        }
        trashPlan.duplicateLabels.append(contentsOf: activeDuplicates.map { $0.account.displayName })
        trashPlan.newAccounts.removeAll { item in
            guard let secret = item.secretData else { return false }
            return activeKeys.contains(item.account.deduplicationKey(secret: secret))
        }
        return OTPBackupRestorePreview(createdAt: payload.createdAt,
                                       deviceName: payload.deviceName,
                                       driftOffset: payload.driftOffset,
                                       active: activePlan, trash: trashPlan)
    }

    /// 两阶段恢复：先把所有要写入的密钥落进新的 Keychain account，
    /// 全部成功后才一次性替换元数据；任何一步失败都清掉新密钥，旧数据不动。
    /// 冲突必须由调用方逐条给选择；没给的按保留本地处理。
    public func applyRestore(_ preview: OTPBackupRestorePreview,
                             payload: OTPBackupPayload,
                             restoreTrash: Bool,
                             applyDriftOffset: Bool,
                             choices: [UUID: OTPBackupConflictChoice]) -> OTPBackupRestoreOutcome {
        enum Pending {
            case newActive(OTPBackupAccount)
            case newTrash(OTPBackupAccount)
            case replaceActive(OTPBackupAccount, existing: OTPAccount)
            case replaceTrash(OTPBackupAccount, existing: OTPAccount)
        }

        var pending: [Pending] = []
        var keptLocal = 0
        let skipped = preview.active.duplicateLabels.count
            + (restoreTrash ? preview.trash.duplicateLabels.count : 0)

        for item in preview.active.newAccounts { pending.append(.newActive(item)) }
        for conflict in preview.active.conflicts {
            switch choices[conflict.incoming.account.id] ?? .keepLocal {
            case .keepLocal: keptLocal += 1
            case .useBackup: pending.append(.replaceActive(conflict.incoming, existing: conflict.existing))
            }
        }
        if restoreTrash {
            for item in preview.trash.newAccounts { pending.append(.newTrash(item)) }
            for conflict in preview.trash.conflicts {
                switch choices[conflict.incoming.account.id] ?? .keepLocal {
                case .keepLocal: keptLocal += 1
                case .useBackup: pending.append(.replaceTrash(conflict.incoming, existing: conflict.existing))
                }
            }
        }

        // 先把密钥全部写进临时分配的新 account。失败时只清这些新 account。
        var writtenKeys: [String] = []
        func writeSecret(_ secret: Data) -> String? {
            let key = UUID().uuidString
            guard secrets.setSecret(secret, for: key) else { return nil }
            writtenKeys.append(key)
            return key
        }
        func rollback() {
            for key in writtenKeys { _ = secrets.removeSecret(for: key) }
        }

        var staged: [(Pending, String)] = []
        for item in pending {
            let incoming: OTPBackupAccount
            switch item {
            case .newActive(let value), .newTrash(let value),
                 .replaceActive(let value, _), .replaceTrash(let value, _):
                incoming = value
            }
            guard let secret = incoming.secretData else {
                rollback()
                return OTPBackupRestoreOutcome(failure: L10n.OTP.Backup.errorSecret)
            }
            guard let key = writeSecret(secret) else {
                let reason = secrets.lastError ?? L10n.OTP.Backup.errorWrite
                rollback()
                return OTPBackupRestoreOutcome(failure: reason)
            }
            staged.append((item, key))
        }

        // 密钥都就位后再动内存与元数据。这里只有一次 persist，失败最多留下孤儿密钥。
        var addedActive = 0
        var addedTrash = 0
        var replaced = 0
        var oldKeys: [String] = []
        for (item, key) in staged {
            switch item {
            case .newActive(let incoming):
                var account = incoming.account
                account.id = UUID()
                account.keychainAccount = key
                account.deletedAt = nil
                account.sortIndex = (accounts.map(\.sortIndex).max() ?? -1) + 1
                accounts.append(account)
                addedActive += 1
            case .newTrash(let incoming):
                var account = incoming.account
                account.id = UUID()
                account.keychainAccount = key
                account.deletedAt = incoming.account.deletedAt ?? Date()
                trashed.insert(account, at: 0)
                addedTrash += 1
            case .replaceActive(let incoming, let existing):
                guard let index = accounts.firstIndex(where: { $0.id == existing.id }) else {
                    _ = secrets.removeSecret(for: key)
                    continue
                }
                var account = incoming.account
                account.id = existing.id
                account.keychainAccount = key
                account.deletedAt = nil
                account.sortIndex = existing.sortIndex
                accounts[index] = account
                oldKeys.append(existing.keychainAccount)
                replaced += 1
            case .replaceTrash(let incoming, let existing):
                guard let index = trashed.firstIndex(where: { $0.id == existing.id }) else {
                    _ = secrets.removeSecret(for: key)
                    continue
                }
                var account = incoming.account
                account.id = existing.id
                account.keychainAccount = key
                account.deletedAt = existing.deletedAt ?? incoming.account.deletedAt
                trashed[index] = account
                oldKeys.append(existing.keychainAccount)
                replaced += 1
            }
        }
        renumber()
        if applyDriftOffset { driftOffset = payload.driftOffset }
        persist()
        for key in oldKeys { _ = secrets.removeSecret(for: key) }
        lastError = nil
        return OTPBackupRestoreOutcome(addedActive: addedActive, addedTrash: addedTrash,
                                       replaced: replaced, keptLocal: keptLocal,
                                       skippedDuplicates: skipped,
                                       driftApplied: applyDriftOffset)
    }

    // MARK: 展示

    /// 清掉钥匙串里没人引用的密钥（历次验收 seed 留下的残渣）。
    /// 元数据为空时**拒绝执行**：宁可留几条孤儿，也不能把真密钥当孤儿删掉。
    /// 回收站里的条目仍然引用密钥，必须一起算进 keeping，否则会被当孤儿误删。
    @discardableResult
    public func purgeOrphanSecrets() -> KeychainSecretStore.SecretPurge? {
        guard !accounts.isEmpty || !trashed.isEmpty,
              let store = secrets as? KeychainSecretStore else { return nil }
        let keeping = Set((accounts + trashed).map(\.keychainAccount))
        let result = store.purgeUnreferenced(keeping: keeping)
        if !result.refused.isEmpty {
            lastError = L10n.OTP.Keychain.orphanRefused(result.refused.count)
        }
        return result
    }

    /// 按 issuer 分组，组内保持手动顺序。⌘1..9 的位次就按这个扁平顺序数。
    public var grouped: [(issuer: String, accounts: [OTPAccount])] {
        var order: [String] = []
        var buckets: [String: [OTPAccount]] = [:]
        for account in accounts {
            let key = account.issuer.isEmpty ? L10n.OTP.unnamed : account.issuer
            if buckets[key] == nil { order.append(key) }
            buckets[key, default: []].append(account)
        }
        return order.map { (issuer: $0, accounts: buckets[$0] ?? []) }
    }

    /// 搜索命中的扁平列表（跨组），⌘1..9 与它一一对应。
    public func visibleAccounts(matching term: String) -> [OTPAccount] {
        let needle = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return accounts }
        return accounts.filter { $0.matches(needle) }
    }

    /// 面板里给的一行摘要：能不能同步、有没有拿不到密钥的条目。
    public var healthNotice: String? {
        let missing = accounts.filter { secret(for: $0) == nil }
        if !missing.isEmpty {
            // 授权被拒和"条目还没同步过来"在界面上长得一样，指出的出路却完全不同
            if secrets.authorizationDenied {
                return L10n.OTP.Health.denied(missing.count)
            }
            return L10n.OTP.Health.missing(missing.count)
        }
        // iCloud 同步与否是签名能力，不是当前账户的健康问题；常驻橙色横幅只会制造焦虑。
        // 这条信息放在导入页的脚注里，按当前签名实际能力显示。
        return nil
    }
}
