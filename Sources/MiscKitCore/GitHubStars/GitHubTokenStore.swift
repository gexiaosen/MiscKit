import Foundation

/// GitHub Personal Access Token 的唯一存放点：钥匙串独立 service、本机保存、不进备份/缓存/日志。
@MainActor
public final class GitHubTokenStore {
    public static let service = "app.misckit.github-stars"
    private static let account = "pat"

    public static var serviceForCurrentBundle: String {
        service(forBundleID: Bundle.main.bundleIdentifier)
    }

    /// 纯函数版：与 OTP 同样的 `.dev` / `.cli` 命名空间分叉，避免测试/开发包撞正式版 Token。
    static func service(forBundleID id: String?) -> String {
        guard let id, !id.isEmpty else { return "\(service).cli" }
        return id.hasSuffix(".dev") ? "\(service).dev" : service
    }

    public static let shared = GitHubTokenStore(
        secrets: KeychainSecretStore(service: serviceForCurrentBundle, synchronizesToCloud: false)
    )

    private let secrets: any SecretStoring

    public init(secrets: any SecretStoring) {
        self.secrets = secrets
    }

    public var token: String? {
        guard let data = secrets.secret(for: Self.account),
              let raw = String(data: data, encoding: .utf8) else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// 写入前先规范化空白；Token 为空时拒绝保存。
    @discardableResult
    public func save(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return secrets.setSecret(Data(trimmed.utf8), for: Self.account)
    }

    @discardableResult
    public func remove() -> Bool {
        let status = secrets.removeSecretWithStatus(for: Self.account)
        return status != .failed
    }
}