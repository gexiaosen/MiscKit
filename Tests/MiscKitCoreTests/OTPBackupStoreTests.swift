import Foundation
import Testing

@testable import MiscKitCore

private let backupTestSecret = Base32.decode("JBSWY3DPEHPK3PXP")!

@MainActor
private func makeBackupTestStore() -> (OTPStore, InMemorySecretStore, OTPTestEnv) {
    let env = OTPTestEnv(prefix: "misckit-otp-backup")
    let secrets = InMemorySecretStore()
    return (env.makeStore(secrets: secrets), secrets, env)
}

private func makeBackupTestEntry(issuer: String = "GitHub", account: String = "me",
                                 secret: Data = backupTestSecret) -> OTPEntry {
    let meta = OTPAccount(issuer: issuer, account: account,
                          keychainAccount: UUID().uuidString)
    return OTPEntry(account: meta, secret: secret)
}

@Suite("OTP 备份：文件落盘与恢复")
struct OTPBackupStoreTests {
    @Test("快照原子写：当前文件更新，旧文件进 last-good，权限是 0600/0700")
    func snapshotAtomicWrite() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("misckit-backup-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = OTPBackupFileStore(directoryURL: dir)
        try store.ensureDirectory()

        let first = Data("first".utf8)
        let second = Data("second".utf8)
        #expect(try store.writeSnapshot(first, previousUnreadable: false) == .written(store.snapshotURL))
        #expect(try store.read(store.snapshotURL) == first)
        _ = try store.writeSnapshot(second, previousUnreadable: false)
        #expect(try store.read(store.snapshotURL) == second)
        #expect(try store.read(store.lastGoodURL) == first)

        let fileAttrs = try FileManager.default.attributesOfItem(atPath: store.snapshotURL.path)
        #expect(fileAttrs[.posixPermissions] as? Int == 0o600)
        let dirAttrs = try FileManager.default.attributesOfItem(atPath: dir.path)
        #expect(dirAttrs[.posixPermissions] as? Int == 0o700)
    }

    @Test("旧快照读不懂时先留冲突副本，绝不直接覆盖")
    func unreadableSnapshotKeepsConflictCopy() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("misckit-backup-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = OTPBackupFileStore(directoryURL: dir)
        try store.ensureDirectory()
        let old = Data("old-unreadable".utf8)
        _ = try store.writeSnapshot(old, previousUnreadable: false)
        let result = try store.writeSnapshot(Data("new".utf8), previousUnreadable: true)
        guard case .writtenWithConflictCopy(_, let conflict) = result else {
            Issue.record("应产生冲突副本")
            return
        }
        #expect(try store.read(conflict) == old)
        #expect(try store.read(store.snapshotURL) == Data("new".utf8))
    }

    @Test("备份正文包含回收站、备注、漂移；密钥缺失时拒绝生成不完整备份")
    @MainActor
    func payloadContentsAndMissingSecret() throws {
        let (store, secrets, env) = makeBackupTestStore()
        defer { env.cleanup() }
        var entry = makeBackupTestEntry()
        entry.account.note = "公司那个"
        #expect(store.add(entry))
        #expect(store.trash(store.accounts[0]))

        let payload = try store.makeBackupPayload(now: Date(timeIntervalSince1970: 100),
                                                  deviceName: "Mac")
        #expect(payload.accounts.isEmpty)
        #expect(payload.trashed.count == 1)
        #expect(payload.trashed[0].account.note == "公司那个")
        #expect(payload.trashed[0].secretData == backupTestSecret)

        let key = store.accounts.first?.keychainAccount ?? store.trashed[0].keychainAccount
        secrets.items.removeValue(forKey: key)
        #expect(throws: OTPBackupError.keychainKeyMissing) {
            try store.makeBackupPayload(deviceName: "Mac")
        }
    }

    @Test("恢复预览分开正常/回收站；两阶段写入后密钥与元数据都能用")
    @MainActor
    func restorePreviewAndApply() throws {
        let (source, _, sourceEnv) = makeBackupTestStore()
        defer { sourceEnv.cleanup() }
        var kept = makeBackupTestEntry(issuer: "GitHub", account: "me")
        kept.account.note = "主账号"
        #expect(source.add(kept))
        #expect(source.add(makeBackupTestEntry(issuer: "GitLab", account: "work")))
        #expect(source.trash(source.accounts.first { $0.issuer == "GitLab" }!))
        let payload = try source.makeBackupPayload(deviceName: "source")

        let (target, targetSecrets, targetEnv) = makeBackupTestStore()
        defer { targetEnv.cleanup() }
        let preview = target.previewRestore(payload)
        #expect(preview.active.newAccounts.count == 1)
        #expect(preview.active.duplicateLabels.isEmpty)
        #expect(preview.active.conflicts.isEmpty)
        #expect(preview.trash.newAccounts.count == 1)

        let outcome = target.applyRestore(preview, payload: payload,
                                          restoreTrash: true, applyDriftOffset: true,
                                          choices: [:])
        #expect(outcome.succeeded)
        #expect(outcome.addedActive == 1)
        #expect(outcome.addedTrash == 1)
        #expect(target.accounts.count == 1)
        #expect(target.trashed.count == 1)
        #expect(target.accounts[0].note == "主账号")
        #expect(target.accounts[0].keychainAccount != payload.accounts[0].account.keychainAccount)
        #expect(targetSecrets.items.count == 2)
        #expect(target.trashed[0].deletedAt != nil)
    }

    @Test("重复恢复不写第二份密钥；同 label 不同 secret 算冲突，按选择保留或替换")
    @MainActor
    func duplicateAndConflict() throws {
        let (store, secrets, env) = makeBackupTestStore()
        defer { env.cleanup() }
        let original = makeBackupTestEntry(issuer: "GitHub", account: "me")
        #expect(store.add(original))
        let payload = try store.makeBackupPayload(deviceName: "test")

        let preview = store.previewRestore(payload)
        #expect(preview.active.newAccounts.isEmpty)
        #expect(preview.active.duplicateLabels == ["GitHub (me)"])
        let duplicateOutcome = store.applyRestore(preview, payload: payload,
                                                  restoreTrash: false, applyDriftOffset: false,
                                                  choices: [:])
        #expect(duplicateOutcome.succeeded)
        #expect(duplicateOutcome.skippedDuplicates == 1)
        #expect(secrets.items.count == 1)

        // 同 label、不同 secret：预览为冲突；保留本地时密钥不变。
        let otherSecret = Base32.decode("MZXW6YTBOI")!
        let replacement = makeBackupTestEntry(issuer: "GitHub", account: "me", secret: otherSecret)
        let conflictPayload = OTPBackupPayload(accounts: [
            OTPBackupAccount(account: replacement.account,
                             secretBase32: Base32.encode(otherSecret))
        ])
        let conflictPreview = store.previewRestore(conflictPayload)
        #expect(conflictPreview.active.conflicts.count == 1)

        let keep = store.applyRestore(conflictPreview, payload: conflictPayload,
                                      restoreTrash: false, applyDriftOffset: false,
                                      choices: [replacement.account.id: .keepLocal])
        #expect(keep.keptLocal == 1)
        #expect(store.secret(for: store.accounts[0]) == backupTestSecret)

        let use = store.applyRestore(conflictPreview, payload: conflictPayload,
                                     restoreTrash: false, applyDriftOffset: false,
                                     choices: [replacement.account.id: .useBackup])
        #expect(use.replaced == 1)
        #expect(store.secret(for: store.accounts[0]) == otherSecret)
        #expect(secrets.items.count == 1)
    }

    @Test("恢复写密钥失败时回滚，不落任何元数据")
    @MainActor
    func restoreFailureRollsBack() throws {
        let (source, _, sourceEnv) = makeBackupTestStore()
        defer { sourceEnv.cleanup() }
        #expect(source.add(makeBackupTestEntry(issuer: "A", account: "a")))
        #expect(source.add(makeBackupTestEntry(issuer: "B", account: "b")))
        let payload = try source.makeBackupPayload(deviceName: "source")

        let (target, targetSecrets, targetEnv) = makeBackupTestStore()
        defer { targetEnv.cleanup() }
        let preview = target.previewRestore(payload)
        targetSecrets.failNextWrite = true
        let outcome = target.applyRestore(preview, payload: payload,
                                          restoreTrash: false, applyDriftOffset: false,
                                          choices: [:])
        #expect(!outcome.succeeded)
        #expect(target.accounts.isEmpty)
        #expect(targetSecrets.items.isEmpty)
    }
}

@Suite("OTP 备份：本地快照管理器")
struct OTPBackupManagerTests {
    @Test("本地快照用 Keychain 随机密钥加密，能读回同一份账户")
    @MainActor
    func localSnapshotRoundTrip() async throws {
        let (store, _, env) = makeBackupTestStore()
        defer { env.cleanup() }
        #expect(store.add(makeBackupTestEntry(issuer: "GitHub", account: "me")))

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("misckit-manager-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let fileStore = OTPBackupFileStore(directoryURL: dir)
        let keyStore = KeychainSecretStore(service: "app.misckit.otp.backup.test.\(UUID().uuidString)",
                                           synchronizesToCloud: false)
        defer { _ = keyStore.removeSecret(for: OTPBackupCrypto.localKeyAccount) }

        let manager = OTPBackupManager(store: store, fileStore: fileStore, keyStore: keyStore)
        await manager.snapshotNow(force: true)
        #expect(manager.lastError == nil)
        #expect(FileManager.default.fileExists(atPath: fileStore.snapshotURL.path))

        let key = try OTPBackupCrypto.localKey(store: keyStore)
        let envelope = try OTPBackupCodec.decodeEnvelope(fileStore.read(fileStore.snapshotURL))
        let payload = try OTPBackupCodec.openLocal(envelope: envelope, key: key)
        #expect(payload.accounts.count == 1)
        #expect(payload.accounts[0].secretData == backupTestSecret)
    }

    @Test("last-good 快照可一键读取并预览，不需要口令")
    @MainActor
    func lastGoodRoundTrip() async throws {
        let (store, _, env) = makeBackupTestStore()
        defer { env.cleanup() }
        #expect(store.add(makeBackupTestEntry(issuer: "GitHub", account: "me")))

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("misckit-lastgood-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let fileStore = OTPBackupFileStore(directoryURL: dir)
        let keyStore = KeychainSecretStore(service: "app.misckit.otp.backup.test.\(UUID().uuidString)",
                                           synchronizesToCloud: false)
        defer { _ = keyStore.removeSecret(for: OTPBackupCrypto.localKeyAccount) }

        let manager = OTPBackupManager(store: store, fileStore: fileStore, keyStore: keyStore)
        await manager.snapshotNow(force: true)
        #expect(manager.lastError == nil)
        #expect(!manager.lastGoodExists)

        #expect(store.add(makeBackupTestEntry(issuer: "GitLab", account: "work")))
        await manager.snapshotNow(force: true)
        #expect(manager.lastError == nil)
        #expect(manager.lastGoodExists)

        let loaded = try await manager.loadLastGood()
        #expect(loaded.payload.accounts.count == 1)
        #expect(loaded.payload.accounts[0].account.issuer == "GitHub")
        #expect(loaded.preview.active.newAccounts.isEmpty)
        #expect(loaded.preview.active.duplicateLabels.count == 1)
    }

    @Test("生命周期：start 接上账户变更回调，stop 断开并取消待写快照")
    @MainActor
    func lifecycleHook() throws {
        let (store, _, env) = makeBackupTestStore()
        defer { env.cleanup() }
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("misckit-lifecycle-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let fileStore = OTPBackupFileStore(directoryURL: dir)
        let keyStore = KeychainSecretStore(service: "app.misckit.otp.backup.test.\(UUID().uuidString)",
                                           synchronizesToCloud: false)
        defer { _ = keyStore.removeSecret(for: OTPBackupCrypto.localKeyAccount) }

        let manager = OTPBackupManager(store: store, fileStore: fileStore, keyStore: keyStore)
        #expect(store.onBackupNeeded == nil)
        manager.start()
        #expect(store.onBackupNeeded != nil)
        manager.stop()
        #expect(store.onBackupNeeded == nil)
    }
}
