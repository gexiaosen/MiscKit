import Foundation

/// 换钥提醒的纯规则：账户用满所选天数就进入“待换钥”，不落库、不导出。
/// 与 Safay 的 reminder 同一套思路：换钥 = 新增一条新密钥，再把旧条目删进回收站。
public enum OTPKeyReminder {
    public static let daysChoices = [30, 60, 180, 360]
    public static let defaultDays = 180

    public static func due(accounts: [OTPAccount], now: Date = Date(),
                           days: Int = defaultDays) -> [OTPAccount] {
        guard days > 0 else { return [] }
        let age = TimeInterval(days) * 86_400
        return accounts.filter { account in
            guard account.deletedAt == nil else { return false }
            return now.timeIntervalSince(account.addedAt) >= age
        }
    }

    public static func daysUsed(_ account: OTPAccount, now: Date = Date()) -> Int {
        max(0, Int(floor(now.timeIntervalSince(account.addedAt) / 86_400)))
    }
}

/// 30 天回收站的时间规则。删除只打标记，密钥继续留在 Keychain；
/// 到期后才真正删除，避免误点一下密钥就没了。
public enum OTPTrash {
    public static let retentionDays = 30
    private static let retention: TimeInterval = TimeInterval(retentionDays) * 86_400

    public static func daysLeft(deletedAt: Date, now: Date = Date()) -> Int {
        let age = max(0, now.timeIntervalSince(deletedAt))
        let left = max(0, retention - age)
        return Int(ceil(left / 86_400))
    }

    public static func isExpired(deletedAt: Date, now: Date = Date()) -> Bool {
        now.timeIntervalSince(deletedAt) >= retention
    }

    public static func expired(in accounts: [OTPAccount], now: Date = Date()) -> [OTPAccount] {
        accounts.filter { account in
            guard let deletedAt = account.deletedAt else { return false }
            return isExpired(deletedAt: deletedAt, now: now)
        }
    }
}
