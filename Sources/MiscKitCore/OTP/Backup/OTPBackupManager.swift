import Foundation
import Observation

/// 一次读取完成、等待用户确认的备份。预览与正文必须一起留着：
/// 用户点“恢复”时不能再读一次文件，否则中间被替换就会出现“看的是 A、恢复的是 B”。
public struct OTPBackupLoaded: Sendable {
    public var envelope: OTPBackupEnvelope
    public var payload: OTPBackupPayload
    public var preview: OTPBackupRestorePreview

    public init(envelope: OTPBackupEnvelope, payload: OTPBackupPayload,
                preview: OTPBackupRestorePreview) {
        self.envelope = envelope
        self.payload = payload
        self.preview = preview
    }
}

/// OTP 备份的唯一入口：本地自动快照、手动口令导出、读取与恢复。
/// 所有文件 IO 与 Argon2 都放在 MainActor 外；面板出码路径不经过这里。
@MainActor
@Observable
public final class OTPBackupManager {
    public static let shared = OTPBackupManager()

    public private(set) var isWorking = false
    public private(set) var lastSnapshotAt: Date?
    public private(set) var lastExportAt: Date?
    public private(set) var lastError: String?
    public private(set) var lastConflictURL: URL?
    public private(set) var snapshotExists = false

    private let store: OTPStore
    private let fileStore: OTPBackupFileStore
    private let keyStore: KeychainSecretStore
    private var scheduledTask: Task<Void, Never>?

    public init(store: OTPStore = .shared,
                fileStore: OTPBackupFileStore = OTPBackupFileStore(),
                keyStore: KeychainSecretStore = KeychainSecretStore(
                    service: OTPBackupCrypto.localKeyServiceForCurrentBundle,
                    synchronizesToCloud: false)) {
        self.store = store
        self.fileStore = fileStore
        self.keyStore = keyStore
        refreshStatus()
    }

    public var snapshotURL: URL { fileStore.snapshotURL }
    public var lastGoodURL: URL { fileStore.lastGoodURL }
    public var lastGoodExists: Bool {
        FileManager.default.fileExists(atPath: fileStore.lastGoodURL.path)
    }

    /// 启动时调用（由 OTP 功能生命周期按开关驱动）：接上账户变更回调、刷新状态，
    /// 并在开启自动快照时补一份。没有账户且从没备份过时不写空文件。
    public func start() {
        store.onBackupNeeded = { [weak self] in self?.scheduleSnapshot() }
        refreshStatus()
        guard store.backupEnabled else { return }
        if !store.allAccounts.isEmpty || snapshotExists {
            scheduleSnapshot()
        }
    }

    /// 关闭功能 / 退出时调用：取消待写快照并断开账户变更回调，不再后台碰磁盘。
    public func stop() {
        cancelScheduledSnapshot()
        store.onBackupNeeded = nil
    }

    /// 账户变更后 2 秒防抖。连续导入/拖动排序只写一份，避免每次按键都碰磁盘。
    public func scheduleSnapshot() {
        guard store.backupEnabled else { return }
        scheduledTask?.cancel()
        scheduledTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            await self?.snapshotNow()
        }
    }

    public func cancelScheduledSnapshot() {
        scheduledTask?.cancel()
        scheduledTask = nil
    }

    /// 立即写一份本地快照。`force` 供设置页手动按钮使用：即使自动快照关掉，
    /// 用户主动点“立即备份”也应当执行。
    public func snapshotNow(force: Bool = false) async {
        guard !isWorking else { return }
        guard force || store.backupEnabled else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            let payload = try store.makeBackupPayload()
            let key = try OTPBackupCrypto.localKey(store: keyStore)

            var previousUnreadable = false
            var revision = 1
            if FileManager.default.fileExists(atPath: fileStore.snapshotURL.path) {
                do {
                    let data = try fileStore.read(fileStore.snapshotURL)
                    let envelope = try OTPBackupCodec.decodeEnvelope(data)
                    _ = try OTPBackupCodec.openLocal(envelope: envelope, key: key)
                    revision = max(envelope.revision + 1, 1)
                } catch {
                    // 读不懂旧快照时绝不静默覆盖：文件层会先留一份 conflict 副本。
                    previousUnreadable = true
                }
            }

            let envelope = try OTPBackupCodec.sealLocal(payload: payload, key: key,
                                                        revision: revision)
            let data = try OTPBackupCodec.encodeEnvelope(envelope)
            let result = try fileStore.writeSnapshot(data, previousUnreadable: previousUnreadable)
            lastSnapshotAt = payload.createdAt
            lastConflictURL = result.conflict
            snapshotExists = true
            lastError = nil
        } catch {
            lastError = Self.message(for: error)
        }
    }

    /// 导出可拷走的口令加密备份。Argon2 在后台线程跑，UI 只看到进度。
    public func export(to url: URL, password: String) async throws {
        guard !isWorking else { throw OTPBackupError.writeFailed }
        if let error = OTPBackupPassword.validate(password) { throw error }
        isWorking = true
        defer { isWorking = false }
        do {
            let payload = try store.makeBackupPayload()
            let envelope = try await Task.detached(priority: .userInitiated) {
                try OTPBackupCodec.sealPortable(payload: payload, password: password)
            }.value
            let data = try OTPBackupCodec.encodeEnvelope(envelope)
            try fileStore.writeExport(data, to: url)
            lastExportAt = Date()
            lastError = nil
        } catch {
            lastError = Self.message(for: error)
            throw error
        }
    }

    /// 读取并解密一个备份，返回预览。文件和口令都不落日志。
    public func loadBackup(from url: URL, password: String) async throws -> OTPBackupLoaded {
        guard !isWorking else { throw OTPBackupError.writeFailed }
        isWorking = true
        defer { isWorking = false }
        do {
            let data = try fileStore.read(url)
            let envelope = try OTPBackupCodec.decodeEnvelope(data)
            let payload = try await Task.detached(priority: .userInitiated) {
                try OTPBackupCodec.openPortable(envelope: envelope, password: password)
            }.value
            let preview = store.previewRestore(payload)
            lastError = nil
            return OTPBackupLoaded(envelope: envelope, payload: payload, preview: preview)
        } catch {
            lastError = Self.message(for: error)
            throw error
        }
    }

    /// 读取上一份本地快照。用的是 Keychain 里的本地密钥，不需要用户再输口令；
    /// 仍然走同一套预览与两阶段恢复，不会直接替换当前数据。
    public func loadLastGood() async throws -> OTPBackupLoaded {
        guard !isWorking else { throw OTPBackupError.writeFailed }
        guard lastGoodExists else { throw OTPBackupError.invalidEnvelope }
        isWorking = true
        defer { isWorking = false }
        do {
            let data = try fileStore.read(fileStore.lastGoodURL)
            let envelope = try OTPBackupCodec.decodeEnvelope(data)
            let key = try OTPBackupCrypto.localKey(store: keyStore)
            let payload = try OTPBackupCodec.openLocal(envelope: envelope, key: key)
            let preview = store.previewRestore(payload)
            lastError = nil
            return OTPBackupLoaded(envelope: envelope, payload: payload, preview: preview)
        } catch {
            lastError = Self.message(for: error)
            throw error
        }
    }

    /// 应用恢复。真正的两阶段写入在 OTPStore 里；这里只负责把用户选择传进去。
    public func restore(_ loaded: OTPBackupLoaded, restoreTrash: Bool,
                        applyDriftOffset: Bool,
                        choices: [UUID: OTPBackupConflictChoice]) -> OTPBackupRestoreOutcome {
        let outcome = store.applyRestore(loaded.preview, payload: loaded.payload,
                                         restoreTrash: restoreTrash,
                                         applyDriftOffset: applyDriftOffset,
                                         choices: choices)
        lastError = outcome.failure
        return outcome
    }

    /// 只读文件头，不解密；设置页显示“上次成功备份”用。
    public func refreshStatus() {
        snapshotExists = FileManager.default.fileExists(atPath: fileStore.snapshotURL.path)
        guard snapshotExists,
              let data = try? fileStore.read(fileStore.snapshotURL),
              let envelope = try? OTPBackupCodec.decodeEnvelope(data) else {
            lastSnapshotAt = nil
            return
        }
        lastSnapshotAt = envelope.createdAt
    }

    public func clearError() {
        lastError = nil
    }

    private static func message(for error: Error) -> String {
        if let backup = error as? OTPBackupError, let description = backup.errorDescription {
            return description
        }
        return error.localizedDescription
    }
}
