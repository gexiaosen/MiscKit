import Foundation

/// GitHub 星标 AI 分析所用的 API Key：独立钥匙串 service，不进入仓库缓存/用户数据/备份/日志。
@MainActor
public final class GitHubAIKeyStore {
    public static let service = "app.misckit.github-stars.ai"
    private static let account = "api-key"

    public static var serviceForCurrentBundle: String {
        service(forBundleID: Bundle.main.bundleIdentifier)
    }

    static func service(forBundleID id: String?) -> String {
        guard let id, !id.isEmpty else { return "\(service).cli" }
        return id.hasSuffix(".dev") ? "\(service).dev" : service
    }

    public static let shared = GitHubAIKeyStore(
        secrets: KeychainSecretStore(service: serviceForCurrentBundle, synchronizesToCloud: false)
    )

    private let secrets: any SecretStoring

    public init(secrets: any SecretStoring) {
        self.secrets = secrets
    }

    public var key: String? {
        guard let data = secrets.secret(for: Self.account),
              let raw = String(data: data, encoding: .utf8) else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    @discardableResult
    public func save(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return secrets.setSecret(Data(trimmed.utf8), for: Self.account)
    }

    @discardableResult
    public func remove() -> Bool {
        secrets.removeSecretWithStatus(for: Self.account) != .failed
    }
}