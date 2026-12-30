import Foundation

@testable import MiscKitCore

/// OTP 测试夹具：每个用例一个临时功能目录（`OTP/` 的真实结构）+ 一个独立的旧版 UserDefaults 域。
/// 构造 `OTPStore(storage:legacyDefaults:secrets:)` 即走与生产相同的迁移/落盘路径，不碰真钥匙串。
@MainActor
final class OTPTestEnv {
    let directory: URL
    let defaults: UserDefaults
    let suite: String

    init(prefix: String) {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        suite = "\(prefix)-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)!
    }

    var storage: FeatureStorage {
        FeatureStorage(id: .otp, directory: directory)
    }

    func makeStore(secrets: SecretStoring) -> OTPStore {
        OTPStore(storage: storage, legacyDefaults: defaults, secrets: secrets)
    }

    func cleanup() {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: directory)
    }
}