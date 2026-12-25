import Foundation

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
