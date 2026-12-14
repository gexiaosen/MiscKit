import Foundation
import Testing

@testable import MiscKitCore

/// P0 吸收项的行为基线：Steam / Battle.net、去重、回收站、换钥提醒。
/// 所有用例都用独立 UserDefaults + 内存密钥仓，不碰真钥匙串。
private let p0Secret = Base32.decode("JBSWY3DPEHPK3PXP")!

private func p0Entry(issuer: String, account: String, secret: Data = p0Secret,
                     kind: OTPKind = .totp, digits: Int = 6, period: Int = 30,
                     addedAt: Date = Date()) -> OTPEntry {
    let meta = OTPAccount(kind: kind, issuer: issuer, account: account,
                          digits: digits, period: period,
                          keychainAccount: UUID().uuidString,
                          addedAt: addedAt)
    return OTPEntry(account: meta, secret: secret)
}

@MainActor
private func makeP0Store() -> (OTPStore, InMemorySecretStore, UserDefaults, String) {
    let suite = "misckit-otp-p0-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    let secrets = InMemorySecretStore()
    return (OTPStore(defaults: defaults, secrets: secrets), secrets, defaults, suite)
}

private func cleanupP0(_ defaults: UserDefaults, _ suite: String) {
    defaults.removePersistentDomain(forName: suite)
}

@Suite("OTP：Steam Guard 与 Battle.net")
struct OTPExtraKindsTests {
    @Test("Steam Guard 与独立实现的向量一致，且只出 5 个字母表字符")
    func steamVector() {
        let date = Date(timeIntervalSince1970: 1_234_567_890)
        let code = SteamGuard.code(secret: p0Secret, date: date)
        #expect(code == "K8G5W")
        #expect(code?.count == 5)
        #expect(code?.allSatisfy { SteamGuard.alphabet.contains($0) } == true)
    }

    @Test("Steam 链接的参数以类型为准：digits/period/algorithm 写了别的值也归一到 5/30/SHA1")
    func steamURIUsesFixedParameters() {
        let result = OtpAuthURI.parse("otpauth://steam/Steam:gamer?secret=MZXW6YTBOI&issuer=Steam&digits=8&period=60&algorithm=SHA512")
        guard case .success(let entry) = result else {
            Issue.record("应解析成功")
            return
        }
        #expect(entry.account.kind == .steam)
        #expect(entry.account.effectiveDigits == 5)
        #expect(entry.account.effectivePeriod == 30)
        #expect(entry.account.effectiveAlgorithm == .sha1)
    }

    @Test("Battle.net 固定 8 位 SHA1 / 30 秒，出码与同参数的 TOTP 一致")
    @MainActor
    func battleNetMatchesTOTP() {
        let result = OtpAuthURI.parse("otpauth://battle/Battle.net:me?secret=\(Base32.encode(p0Secret))")
        guard case .success(let entry) = result else {
            Issue.record("应解析成功")
            return
        }
        #expect(entry.account.kind == .battle)
        #expect(entry.account.effectiveDigits == 8)
        #expect(entry.account.effectiveAlgorithm == .sha1)
        #expect(entry.account.effectivePeriod == 30)

        let (store, _, defaults, suite) = makeP0Store()
        defer { cleanupP0(defaults, suite) }
        #expect(store.add(OTPEntry(account: entry.account, secret: p0Secret)))
        let date = Date(timeIntervalSince1970: 59)
        let expected = TOTP.code(secret: p0Secret, date: date, digits: 8, algorithm: .sha1)
        #expect(expected != nil)
        #expect(store.code(for: entry.account, date: date) == expected)
    }
}

@MainActor
@Suite("OTP：导入去重")
struct OTPDedupTests {
    @Test("同一条账户第二次添加只报重复，不再写第二条密钥")
    func duplicateSkipsKeychain() {
        let (store, secrets, defaults, suite) = makeP0Store()
        defer { cleanupP0(defaults, suite) }

        #expect(store.add(p0Entry(issuer: "GitHub", account: "octocat")))
        let again = p0Entry(issuer: " github ", account: "OCTOCAT",
                            secret: Base32.decode(Base32.encode(p0Secret).lowercased())!)
        guard case .duplicate(let name) = store.addDetailed(again) else {
            Issue.record("应报重复")
            return
        }
        #expect(name == "GitHub (octocat)")
        #expect(store.accounts.count == 1)
        #expect(secrets.items.count == 1, "重复条目不能多留一份密钥")
    }

    @Test("同 issuer/account 但密钥不同是换钥，不是重复")
    func rotatedSecretIsNotDuplicate() {
        let (store, secrets, defaults, suite) = makeP0Store()
        defer { cleanupP0(defaults, suite) }

        #expect(store.add(p0Entry(issuer: "GitHub", account: "octocat")))
        #expect(store.add(p0Entry(issuer: "GitHub", account: "octocat",
                                 secret: Data("a different secret".utf8))))
        #expect(store.accounts.count == 2)
        #expect(secrets.items.count == 2)
    }

    @Test("批量导入把重复数单独报出来")
    func importReportsDuplicates() {
        let (store, _, defaults, suite) = makeP0Store()
        defer { cleanupP0(defaults, suite) }

        let entry = p0Entry(issuer: "A", account: "me")
        let result = store.importEntries([entry, entry])
        #expect(result.added == 1)
        #expect(result.duplicates.count == 1)
        #expect(result.failures.isEmpty)
    }

    @Test("字段规范化：两层 percent 解码、去换行、大小写不敏感")
    func canonicalParsing() {
        let result = OtpAuthURI.parse(
            "otpauth://totp/Site%2520Name:user%2540example.com?secret=\(Base32.encode(p0Secret))&issuer=Site%2520Name"
        )
        guard case .success(let entry) = result else {
            Issue.record("应解析成功")
            return
        }
        #expect(entry.account.issuer == "Site Name")
        #expect(entry.account.account == "user@example.com")
    }

    @Test("调试输出不包含密钥")
    func debugRedactsSecret() {
        let entry = p0Entry(issuer: "GitHub", account: "octocat")
        #expect(entry.debugDescription.contains("<redacted>"))
        #expect(!entry.debugDescription.contains(Base32.encode(p0Secret)))
    }
}

@MainActor
@Suite("OTP：30 天回收站")
struct OTPTrashTests {
    @Test("删除只打标记，密钥还在；恢复后回到列表")
    func trashKeepsSecretAndRestores() {
        let (store, secrets, defaults, suite) = makeP0Store()
        defer { cleanupP0(defaults, suite) }

        #expect(store.add(p0Entry(issuer: "A", account: "me")))
        let account = store.accounts[0]
        #expect(store.trash(account))
        #expect(store.accounts.isEmpty)
        #expect(store.trashed.count == 1)
        #expect(secrets.items[account.keychainAccount] == p0Secret, "30 天内密钥必须留着")

        #expect(store.restore(store.trashed[0]))
        #expect(store.accounts.count == 1)
        #expect(store.trashed.isEmpty)
        #expect(store.accounts[0].deletedAt == nil)
    }

    @Test("到期清理：30 天前删除的条目连密钥一起移除")
    func purgeExpiredRemovesSecret() {
        let (store, secrets, defaults, suite) = makeP0Store()
        defer { cleanupP0(defaults, suite) }

        #expect(store.add(p0Entry(issuer: "A", account: "me")))
        let account = store.accounts[0]
        #expect(store.trash(account, now: Date().addingTimeInterval(-31 * 86_400)))
        let result = store.purgeExpired()
        #expect(result.deleted == ["A (me)"])
        #expect(store.trashed.isEmpty)
        #expect(secrets.items[account.keychainAccount] == nil)
    }

    @Test("清空回收站失败时保留元数据，下次还能重试")
    func emptyTrashFailureKeepsMetadata() {
        let (store, secrets, defaults, suite) = makeP0Store()
        defer { cleanupP0(defaults, suite) }

        #expect(store.add(p0Entry(issuer: "A", account: "me")))
        let account = store.accounts[0]
        #expect(store.trash(account))
        secrets.failNextRemove = true
        let result = store.emptyTrash()
        #expect(result.refused == ["A (me)"])
        #expect(store.trashed.count == 1)
        #expect(secrets.items[account.keychainAccount] == p0Secret)
    }

    @Test("30 天边界：剩余天数向上取整，刚到 30 天算到期")
    func retentionBoundary() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        #expect(OTPTrash.daysLeft(deletedAt: now.addingTimeInterval(-29.2 * 86_400), now: now) == 1)
        #expect(OTPTrash.daysLeft(deletedAt: now.addingTimeInterval(-30 * 86_400), now: now) == 0)
        #expect(OTPTrash.isExpired(deletedAt: now.addingTimeInterval(-30 * 86_400), now: now))
        #expect(!OTPTrash.isExpired(deletedAt: now.addingTimeInterval(-29 * 86_400), now: now))
    }
}

@MainActor
@Suite("OTP：换钥提醒")
struct OTPKeyReminderTests {
    @Test("按 addedAt 算到期，回收站条目不参与")
    func dueUsesAgeAndExcludesDeleted() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        var old = OTPAccount(issuer: "Old", account: "me",
                             keychainAccount: "old", addedAt: now.addingTimeInterval(-31 * 86_400))
        let fresh = OTPAccount(issuer: "Fresh", account: "me",
                              keychainAccount: "fresh", addedAt: now.addingTimeInterval(-29 * 86_400))
        #expect(OTPKeyReminder.due(accounts: [old, fresh], now: now, days: 30).map(\.issuer) == ["Old"])

        old.deletedAt = now
        #expect(OTPKeyReminder.due(accounts: [old, fresh], now: now, days: 30).isEmpty)
    }

    @Test("到期账户进“待换钥”虚拟组，并从原 issuer 组移走")
    func groupedPutsDueFirst() {
        let (store, _, defaults, suite) = makeP0Store()
        defer { cleanupP0(defaults, suite) }

        #expect(store.add(p0Entry(issuer: "Fresh", account: "me")))
        #expect(store.add(p0Entry(issuer: "Old", account: "me",
                                 addedAt: Date().addingTimeInterval(-31 * 86_400))))
        store.keyReminderDays = 30
        let groups = store.grouped
        #expect(groups.first?.issuer == L10n.OTP.keyReminderSection)
        #expect(groups.first?.accounts.map(\.issuer) == ["Old"])
        #expect(groups.dropFirst().flatMap(\.accounts).map(\.issuer) == ["Fresh"])
        #expect(store.keyReminderDue().count == 1)
    }

    @Test("0 天等于关闭提醒")
    func zeroDaysDisables() {
        let account = OTPAccount(issuer: "Old", account: "me", keychainAccount: "old",
                                 addedAt: Date().addingTimeInterval(-400 * 86_400))
        #expect(OTPKeyReminder.due(accounts: [account], days: 0).isEmpty)
    }
}
