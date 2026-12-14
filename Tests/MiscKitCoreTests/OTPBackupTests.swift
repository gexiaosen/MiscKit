import Foundation
import Testing

@testable import MiscKitCore

private func backupAccount(issuer: String, account: String,
                           secret: Data = Base32.decode("JBSWY3DPEHPK3PXP")!) -> OTPBackupAccount {
    let meta = OTPAccount(issuer: issuer, account: account,
                          keychainAccount: UUID().uuidString)
    return OTPBackupAccount(account: meta, secretBase32: Base32.encode(secret))
}

@Suite("OTP 备份：Argon2id 与信封")
struct OTPBackupCryptoTests {
    @Test("Argon2id 与参考实现的小参数向量一致")
    func argon2idVector() throws {
        // libargon2 src/test.c：password / somesalt / t=2 / m=256 KiB / p=1 / 32B
        let key = try OTPBackupCrypto.deriveKey(
            password: "password",
            salt: Data("somesalt".utf8),
            parameters: OTPBackupKDFParameters(timeCost: 2, memoryKiB: 256, parallelism: 1)
        )
        let expected = Data(base64Encoded: "nf65EOgLrQMR/uIPnA4rEsF5h7TKyQwu9U1bMCHGi/4=")!
        #expect(key.data == expected)

        // p=2 的无 secret/AD 向量；C target 以 ARGON2_NO_THREADS 编译，串行执行也必须同结果。
        let parallelKey = try OTPBackupCrypto.deriveKey(
            password: "password",
            salt: Data("somesalt".utf8),
            parameters: OTPBackupKDFParameters(timeCost: 2, memoryKiB: 256, parallelism: 2)
        )
        let parallelExpected = Data(base64Encoded: "bQk8UB/VmZZF4Oo79iDXuL5/0ttZwg2f/5U52iv1cDc=")!
        #expect(parallelKey.data == parallelExpected)
    }

    @Test("本地信封可用同一把钥匙往返，且篡改密文会被认证拒绝")
    func localRoundtripAndTamper() throws {
        let key = SecretBytes(try OTPBackupCrypto.randomBytes(32))
        let payload = OTPBackupPayload(deviceName: "test",
                                       accounts: [backupAccount(issuer: "GitHub", account: "me")])
        let envelope = try OTPBackupCodec.sealLocal(payload: payload, key: key)
        let opened = try OTPBackupCodec.openLocal(envelope: envelope, key: key)
        #expect(opened == payload)

        var tampered = envelope
        tampered.ciphertext[tampered.ciphertext.startIndex] ^= 0x01
        #expect(throws: OTPBackupError.authenticationFailed) {
            try OTPBackupCodec.openLocal(envelope: tampered, key: key)
        }
    }

    @Test("口令信封：正确口令可开，错误口令只报认证失败")
    func portableRoundtripAndWrongPassword() throws {
        let payload = OTPBackupPayload(accounts: [backupAccount(issuer: "GitHub", account: "me")])
        let envelope = try OTPBackupCodec.sealPortable(payload: payload,
                                                       password: "correct horse battery staple 9!")
        let opened = try OTPBackupCodec.openPortable(envelope: envelope,
                                                     password: "correct horse battery staple 9!")
        #expect(opened == payload)

        #expect(throws: OTPBackupError.authenticationFailed) {
            try OTPBackupCodec.openPortable(envelope: envelope, password: "wrong password 123!")
        }
    }

    @Test("未知版本、非法 KDF 参数、坏 JSON 各自报对错误")
    func envelopeValidation() throws {
        let params = OTPBackupKDFParameters.recommended
        let envelope = OTPBackupEnvelope(kdf: .argon2id, kdfParameters: params,
                                         salt: Data(repeating: 1, count: 32),
                                         nonce: Data(repeating: 2, count: 12),
                                         tag: Data(repeating: 3, count: 16),
                                         ciphertext: Data([1]))
        var badVersion = envelope
        badVersion.version = 99
        #expect(throws: OTPBackupError.unsupportedFormat) { try OTPBackupCodec.validate(badVersion) }

        var tooMuchMemory = envelope
        tooMuchMemory.kdfParameters?.memoryKiB = OTPBackupFormat.maxMemoryKiB + 1
        #expect(throws: OTPBackupError.invalidKDFParameters) {
            try OTPBackupCodec.validate(tooMuchMemory)
        }

        #expect(throws: OTPBackupError.invalidEnvelope) {
            try OTPBackupCodec.decodeEnvelope(Data("not json".utf8))
        }
    }

    @Test("口令规则：弱口令拒绝，6 词助记口令可接受")
    func passwordRules() {
        #expect(OTPBackupPassword.validate("12345678") == .passwordTooWeak)
        #expect(OTPBackupPassword.validate("short") == .invalidPassword)
        #expect(OTPBackupPassword.validate("密码密码密码密码") == .unsupportedPasswordCharacter)

        let phrase = OTPBackupPassword.generatePassphrase()
        #expect(phrase.split(separator: " ").count == 6)
        #expect(OTPBackupPassword.validate(phrase) == nil)
        #expect(OTPBackupPassword.strength(phrase) >= .fair)
    }
}
