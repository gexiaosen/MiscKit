import Foundation
import Testing
@testable import MiscKitCore

@Suite("OTP：站点图标域名推断")
struct OTPIconDomainTests {
    private func account(issuer: String, name: String = "user", iconDomain: String? = nil) -> OTPAccount {
        OTPAccount(issuer: issuer, account: name, keychainAccount: UUID().uuidString,
                   iconDomain: iconDomain)
    }

    @Test("明确域名覆盖优先于任何推断")
    func explicitOverrideWins() {
        let account = account(issuer: "Aliyun", iconDomain: "https://icons.example.com/path")
        #expect(OTPIconDomain.inferred(for: account) == "icons.example.com")
    }

    @Test("issuer 里带网址时取主机名")
    func urlInIssuer() {
        #expect(OTPIconDomain.inferred(for: account(issuer: "https://www.aliyun.com/console")) == "www.aliyun.com")
    }

    @Test("账户是邮箱时取邮箱域名")
    func emailInAccount() {
        #expect(OTPIconDomain.inferred(for: account(issuer: "GitHub", name: "eason@example.com")) == "example.com")
    }

    @Test("常见服务名映射")
    func commonAliases() {
        #expect(OTPIconDomain.inferred(for: account(issuer: "Aliyun")) == "aliyun.com")
        #expect(OTPIconDomain.inferred(for: account(issuer: "M-Team - TP")) == "m-team.cc")
        #expect(OTPIconDomain.inferred(for: account(issuer: "Twitter")) == "x.com")
        #expect(OTPIconDomain.inferred(for: account(issuer: "Steam Guard")) == "steamcommunity.com")
    }

    @Test("纯服务名或带空格内容不乱猜")
    func refusesAmbiguousInput() {
        #expect(OTPIconDomain.normalized("4A") == nil)
        #expect(OTPIconDomain.normalized("not a domain") == nil)
        #expect(OTPIconDomain.normalized("https://") == nil)
        #expect(OTPIconDomain.normalized("localhost") == nil)
    }

    @Test("归一化会去掉协议、路径、末尾点和大小写")
    func normalization() {
        #expect(OTPIconDomain.normalized("HTTPS://Example.COM./path?q=1") == "example.com")
        #expect(OTPIconDomain.normalized("example.com/") == "example.com")
        #expect(OTPIconDomain.normalized("  example.com  ") == "example.com")
    }
}
