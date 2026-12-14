import CryptoKit
import Foundation
import Testing
@testable import MiscKitCore

@Suite("OTP 外部导入")
struct OTPImportTests {
    private let secretA = "MZXW6YTBOI"
    private let secretB = "JBSWY3DPEHPK3PXP"
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    private func parse(_ text: String, password: String? = nil,
                       now: Date? = nil) throws -> OTPImportReport {
        try OTPImportService.parse(data: Data(text.utf8), password: password,
                                   now: now ?? self.now)
    }

    @Test("Aegis 明文：TOTP、HOTP、备注与不支持条目计数")
    func aegisPlain() throws {
        let report = try parse("""
        {
          "version": 1,
          "header": {"slots": null},
          "db": {
            "version": 2,
            "entries": [
              {
                "type": "totp",
                "name": "alex@example.test",
                "issuer": "Example",
                "note": "工作号",
                "info": {"secret": "\(secretA)", "algo": "SHA256", "digits": 8, "period": 60}
              },
              {
                "type": "hotp",
                "name": "legacy",
                "issuer": "Legacy",
                "info": {"secret": "\(secretB)", "algo": "SHA1", "digits": 8, "counter": 7}
              },
              {
                "type": "totp",
                "name": "bad",
                "issuer": "Bad",
                "info": {"secret": "not-base32", "digits": 6, "period": 30}
              }
            ]
          }
        }
        """)

        #expect(report.format == .aegis)
        #expect(report.entries.count == 2)
        #expect(report.skipped == 1)
        #expect(report.entries[0].account.issuer == "Example")
        #expect(report.entries[0].account.account == "alex@example.test")
        #expect(report.entries[0].account.algorithm == .sha256)
        #expect(report.entries[0].account.digits == 8)
        #expect(report.entries[0].account.period == 60)
        #expect(report.entries[0].account.note == "工作号")
        #expect(report.entries[1].account.kind == .hotp)
        #expect(report.entries[1].account.counter == 7)
    }

    @Test("Aegis 加密导出识别但暂不支持")
    func aegisEncrypted() {
        let json = """
        {"version": 1, "header": {"slots": [{"type": 1}]}, "db": "ZW5jcnlwdGVk"}
        """
        #expect(throws: OTPImportFileError.encryptedUnsupported(.aegis)) {
            _ = try parse(json, password: "anything")
        }
    }

    @Test("2FAS：账号、算法与 Steam 固定参数")
    func twoFASPlain() throws {
        let report = try parse("""
        {
          "schemaVersion": 4,
          "appName": "2FAS",
          "services": [
            {
              "name": "Example",
              "secret": "\(secretA)",
              "otp": {"tokenType": "TOTP", "algorithm": "SHA256", "digits": 8, "period": 60,
                      "account": "alex@example.test"}
            },
            {
              "name": "Steam",
              "secret": "\(secretB)",
              "otp": {"tokenType": "STEAM", "algorithm": "SHA512", "digits": 6, "period": 30,
                      "account": "gamer"}
            },
            {
              "name": "Yandex",
              "secret": "\(secretA)",
              "otp": {"tokenType": "YANDEX"}
            }
          ]
        }
        """)

        #expect(report.format == .twoFAS)
        #expect(report.entries.count == 2)
        #expect(report.skipped == 1)
        #expect(report.entries[0].account.account == "alex@example.test")
        #expect(report.entries[0].account.algorithm == .sha256)
        #expect(report.entries[0].account.digits == 8)
        #expect(report.entries[0].account.period == 60)
        #expect(report.entries[1].account.kind == .steam)
        #expect(report.entries[1].account.effectiveDigits == 5)
        #expect(report.entries[1].account.effectivePeriod == 30)
    }

    @Test("2FAS 加密导出：缺口令提示，正确口令可导入")
    func twoFASEncrypted() throws {
        let salt = Data(repeating: 7, count: 32)
        let password = "2fas-password"
        let services: [[String: Any]] = [[
            "name": "Example",
            "secret": secretA,
            "otp": ["tokenType": "TOTP", "account": "alex@example.test",
                    "algorithm": "SHA256", "digits": 8, "period": 60]
        ]]
        let plaintext = try JSONSerialization.data(withJSONObject: services)
        let key = try OTPImportCrypto.pbkdf2SHA256(password: password, salt: salt,
                                                    iterations: 10_000, keyLength: 32)
        let sealed = try AES.GCM.seal(plaintext, using: SymmetricKey(data: key.data))
        let encrypted = [
            (sealed.ciphertext + sealed.tag).base64EncodedString(),
            salt.base64EncodedString(),
            Data(sealed.nonce).base64EncodedString()
        ].joined(separator: ":")
        let json = try JSONSerialization.data(withJSONObject: [
            "schemaVersion": 4, "servicesEncrypted": encrypted
        ])

        #expect(throws: OTPImportFileError.passwordRequired(.twoFAS)) {
            _ = try OTPImportService.parse(data: json, now: now)
        }
        #expect(throws: OTPImportFileError.wrongPassword) {
            _ = try OTPImportService.parse(data: json, password: "wrong", now: now)
        }

        let report = try OTPImportService.parse(data: json, password: password, now: now)
        #expect(report.format == .twoFAS)
        #expect(report.entries.count == 1)
        #expect(report.entries[0].account.account == "alex@example.test")
        #expect(report.entries[0].account.algorithm == .sha256)
        #expect(report.entries[0].account.digits == 8)
    }

    @Test("Bitwarden：otpauth、steam 链接、裸密钥与纯密码条目")
    func bitwardenPlain() throws {
        let report = try parse("""
        {
          "encrypted": false,
          "items": [
            {
              "name": "Example",
              "login": {
                "username": "alex@example.test",
                "totp": "otpauth://totp/Example:alex%40example.test?secret=\(secretA)&issuer=Example"
              }
            },
            {"name": "Steam", "login": {"username": "gamer", "totp": "steam://\(secretB)"}},
            {"name": "Plain", "login": {"username": "bob@example.test", "totp": "\(secretA)"}},
            {"name": "Only Password", "login": {"username": "carol@example.test", "password": "x"}}
          ]
        }
        """)

        #expect(report.format == .bitwarden)
        #expect(report.entries.count == 3)
        #expect(report.skipped == 0)
        #expect(report.entries[0].account.issuer == "Example")
        #expect(report.entries[1].account.kind == .steam)
        #expect(report.entries[2].account.issuer == "Plain")
        #expect(report.entries[2].account.account == "bob@example.test")
    }

    @Test("Bitwarden 加密导出识别但暂不支持")
    func bitwardenEncrypted() {
        let json = """
        {"encrypted": true, "data": "ZW5jcnlwdGVk"}
        """
        #expect(throws: OTPImportFileError.encryptedUnsupported(.bitwarden)) {
            _ = try parse(json, password: "anything")
        }
    }

    @Test("Authenticator：UUID 键、百分号解码、Steam 与 HOTP")
    func authenticatorPlain() throws {
        let report = try parse("""
        {
          "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa": {
            "account": "alex%40example.test", "issuer": "Example",
            "secret": "\(secretA)", "type": "totp", "algorithm": "SHA256",
            "digits": 8, "period": 60, "dataType": "OTPStorage", "encrypted": false,
            "index": 0
          },
          "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb": {
            "account": "gamer", "issuer": "Steam", "secret": "\(secretB)",
            "type": "steam", "algorithm": "SHA512", "digits": 6, "period": 30,
            "encrypted": false, "index": 1
          },
          "cccccccc-cccc-4ccc-8ccc-cccccccccccc": {
            "account": "legacy", "issuer": "Legacy", "secret": "\(secretB)",
            "type": "hotp", "digits": 8, "counter": 5, "encrypted": false, "index": 2
          }
        }
        """)

        #expect(report.format == .authenticator)
        #expect(report.entries.count == 3)
        #expect(report.entries[0].account.account == "alex@example.test")
        #expect(report.entries[1].account.kind == .steam)
        #expect(report.entries[2].account.kind == .hotp)
        #expect(report.entries[2].account.counter == 5)
    }

    @Test("Authenticator v3 加密导出：Safay golden 口令正确可导入")
    func authenticatorEncrypted() throws {
        let fixture = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/authenticator-v3-encrypted.json")
        let data = try Data(contentsOf: fixture)

        #expect(throws: OTPImportFileError.passwordRequired(.authenticator)) {
            _ = try OTPImportService.parse(data: data, now: now)
        }
        #expect(throws: OTPImportFileError.wrongPassword) {
            _ = try OTPImportService.parse(data: data, password: "wrong", now: now)
        }

        let report = try OTPImportService.parse(data: data,
                                                password: "authenticator-password",
                                                now: now)
        #expect(report.format == .authenticator)
        #expect(report.entries.count == 2)
        #expect(report.entries[0].account.issuer == "Second")
        #expect(report.entries[0].account.account == "second")
        #expect(report.entries[0].secret == (Base32.decode(secretB) ?? Data()))
        #expect(report.entries[0].account.algorithm == .sha1)
        #expect(report.entries[0].account.digits == 6)
        #expect(report.entries[0].account.period == 30)
        #expect(report.entries[1].account.issuer == "Example")
        #expect(report.entries[1].account.account == "user@example.com")
        #expect(report.entries[1].secret == (Base32.decode(secretA) ?? Data()))
        #expect(report.entries[1].account.algorithm == .sha512)
        #expect(report.entries[1].account.digits == 8)
        #expect(report.entries[1].account.period == 45)
    }

    @Test("CSV：带逗号的引号字段、OTPAuth 列、Steam 与纯密码行")
    func csvApplePasswords() throws {
        let report = try parse("""
        Title,URL,Username,Password,Notes,OTPAuth
        "Example, Inc",https://example.test,alex@example.test,"p,a",note,"otpauth://totp/Example:alex%40example.test?secret=\(secretA)&issuer=Example"
        Steam,https://steamcommunity.test,gamer,pw,,"steam://\(secretB)"
        OnlyPassword,https://example.test,bob,pw,,
        """)

        #expect(report.format == .csv)
        #expect(report.entries.count == 2)
        #expect(report.skipped == 0)
        #expect(report.entries[0].account.issuer == "Example")
        #expect(report.entries[1].account.kind == .steam)
    }

    @Test("CSV：裸 Base32 密钥列按 TOTP 导入")
    func csvBareSecret() throws {
        let report = try parse("""
        Name,Username,OTP
        Example,alex@example.test,\(secretA)
        """)

        #expect(report.format == .csv)
        #expect(report.entries.count == 1)
        #expect(report.entries[0].account.kind == .totp)
        #expect(report.entries[0].account.issuer == "Example")
        #expect(report.entries[0].account.account == "alex@example.test")
    }

    @Test("纯文本：otpauth 列表与 steam://")
    func textList() throws {
        let report = try parse("""
        # exported links
        otpauth://totp/Example:alex%40example.test?secret=\(secretA)&issuer=Example
        steam://\(secretB)
        """)

        #expect(report.format == .otpauthText)
        #expect(report.entries.count == 2)
        #expect(report.entries[1].account.kind == .steam)
        #expect(report.entries[1].account.issuer == "Steam")
    }

    @Test("otpauth 编码能还原账户与密钥")
    func otpauthEncodeRoundTrip() throws {
        let account = OTPAccount(kind: .totp, issuer: "Example", account: "alex@example.test",
                                 algorithm: .sha256, digits: 8, period: 60,
                                 keychainAccount: UUID().uuidString,
                                 addedAt: now)
        let secret = Base32.decode(secretA)!
        let encoded = OtpAuthURI.encode(account: account, secret: secret)
        #expect(encoded.hasPrefix("otpauth://totp/"))
        switch OtpAuthURI.parse(encoded, now: now) {
        case .success(let entry):
            #expect(entry.account.issuer == "Example")
            #expect(entry.account.account == "alex@example.test")
            #expect(entry.account.algorithm == .sha256)
            #expect(entry.account.digits == 8)
            #expect(entry.account.period == 60)
            #expect(entry.secret == secret)
        case .failure(let error):
            Issue.record("编码后应能解析：\(error)")
        }

        let steam = OTPAccount(kind: .steam, issuer: "Steam", account: "gamer",
                               keychainAccount: UUID().uuidString, addedAt: now)
        let steamEncoded = OtpAuthURI.encode(account: steam, secret: secret)
        guard case .success(let steamEntry) = OtpAuthURI.parse(steamEncoded, now: now) else {
            Issue.record("Steam 编码后应能解析")
            return
        }
        #expect(steamEntry.account.kind == .steam)
        #expect(steamEntry.account.account == "gamer")
    }

    @Test("MiscKit 备份文件要回设置页恢复，不走导入")
    func misckitBackupIsRejected() {
        #expect(throws: OTPImportFileError.misckitBackup) {
            _ = try parse("{\"format\":\"misckit.otp.backup\",\"version\":1}")
        }
    }

    @Test("文件上限、非 UTF-8 与无法识别的文本")
    func fileGuardrails() throws {
        #expect(throws: OTPImportFileError.fileTooLarge) {
            _ = try OTPImportService.parse(data: Data(repeating: 0x41,
                                                      count: OTPImportService.maxFileBytes + 1))
        }
        #expect(throws: OTPImportFileError.unreadable) {
            _ = try OTPImportService.parse(data: Data([0xFF, 0xFE, 0xFD]))
        }
        #expect(throws: OTPImportFileError.unsupportedFormat) {
            _ = try parse("这不是任何验证器备份")
        }
    }

    @Test("格式认得但没有可导入条目时明确报错")
    func noSupportedAccounts() {
        let json = """
        {"version": 1, "header": {"slots": null}, "db": {"version": 2, "entries": []}}
        """
        #expect(throws: OTPImportFileError.noSupportedAccounts(.aegis)) {
            _ = try parse(json)
        }
    }
}
