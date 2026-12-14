import CommonCrypto
import CryptoKit
import Foundation

/// 外部备份里用到的两种老派加密原语。只服务导入路径，不参与 MiscKit 自己的备份格式。
/// - 2FAS：PBKDF2-HMAC-SHA256(10,000) + AES-256-GCM，`ciphertext:tag:salt:iv` 分开存。
/// - Authenticator v3：Argon2id 验证 + CryptoJS `Salted__` (AES-256-CBC / EVP_BytesToKey-MD5)。
enum OTPImportCrypto {
    // MARK: PBKDF2

    static func pbkdf2SHA256(password: String, salt: Data, iterations: Int,
                             keyLength: Int) throws -> SecretBytes {
        guard iterations > 0, keyLength > 0, !salt.isEmpty else {
            throw OTPImportFileError.invalidEncryptedFile
        }
        var passwordData = Data(password.utf8)
        defer { passwordData.resetBytes(in: passwordData.startIndex..<passwordData.endIndex) }
        let key = SymmetricKey(data: passwordData)
        var derived = Data()
        var block: UInt32 = 1

        while derived.count < keyLength {
            var blockSalt = salt
            blockSalt.append(contentsOf: withUnsafeBytes(of: block.bigEndian) { Data($0) })
            var u = Data(HMAC<SHA256>.authenticationCode(for: blockSalt, using: key))
            var t = u
            if iterations > 1 {
                for _ in 1..<iterations {
                    u = Data(HMAC<SHA256>.authenticationCode(for: u, using: key))
                    for index in t.indices { t[index] ^= u[index] }
                }
            }
            derived.append(t)
            block &+= 1
        }
        return SecretBytes(derived.prefix(keyLength))
    }

    // MARK: OpenSSL / CryptoJS

    /// CryptoJS `AES.encrypt(text, passphrase)` 的 `Salted__` 格式。
    static func cryptojsDecrypt(_ encrypted: String, passphrase: String) throws -> Data {
        guard let sealed = decodeBase64(encrypted) else {
            throw OTPImportFileError.invalidEncryptedFile
        }
        let header = Data("Salted__".utf8)
        guard sealed.count > header.count + 8,
              sealed.prefix(header.count) == header else {
            throw OTPImportFileError.invalidEncryptedFile
        }
        let salt = sealed[header.count..<header.count + 8]
        let ciphertext = sealed[(header.count + 8)...]
        guard ciphertext.count % kCCBlockSizeAES128 == 0 else {
            throw OTPImportFileError.invalidEncryptedFile
        }

        let material = evpBytesToKey(password: passphrase, salt: Data(salt), length: 48)
        let key = material.prefix(32)
        let iv = material.suffix(16)
        var output = Data(count: ciphertext.count + kCCBlockSizeAES128)
        let outputCapacity = output.count
        var written = 0

        let status = key.withUnsafeBytes { keyBytes in
            iv.withUnsafeBytes { ivBytes in
                ciphertext.withUnsafeBytes { inputBytes in
                    output.withUnsafeMutableBytes { outputBytes in
                        CCCrypt(CCOperation(kCCDecrypt),
                                CCAlgorithm(kCCAlgorithmAES),
                                CCOptions(kCCOptionPKCS7Padding),
                                keyBytes.baseAddress, key.count,
                                ivBytes.baseAddress,
                                inputBytes.baseAddress, ciphertext.count,
                                outputBytes.baseAddress, outputCapacity,
                                &written)
                    }
                }
            }
        }
        guard status == kCCSuccess else {
            throw OTPImportFileError.invalidEncryptedFile
        }
        output.removeSubrange(written..<output.count)
        return output
    }

    /// OpenSSL `EVP_BytesToKey` MD5，一轮。输出 48 字节 = AES-256 key + 16 字节 IV。
    private static func evpBytesToKey(password: String, salt: Data, length: Int) -> Data {
        var previous = Data()
        var derived = Data()
        let passwordData = Data(password.utf8)
        while derived.count < length {
            var input = Data()
            input.append(previous)
            input.append(passwordData)
            input.append(salt)
            let digest = Data(Insecure.MD5.hash(data: input))
            derived.append(digest)
            previous = digest
        }
        return derived.prefix(length)
    }

    // MARK: PHC / Argon2id 验证

    struct PHCParameters {
        let timeCost: UInt32
        let memoryKiB: UInt32
        let parallelism: UInt32
        let salt: Data
        let hash: Data
    }

    static func parsePHC(_ value: String) -> PHCParameters? {
        let parts = value.split(separator: "$", omittingEmptySubsequences: false)
        guard parts.count == 6, parts[1] == "argon2id", parts[2] == "v=19" else { return nil }
        var timeCost: UInt32?
        var memoryKiB: UInt32?
        var parallelism: UInt32?
        for item in parts[3].split(separator: ",") {
            let pair = item.split(separator: "=", maxSplits: 1)
            guard pair.count == 2, let number = UInt32(pair[1]) else { return nil }
            switch pair[0] {
            case "t": timeCost = number
            case "m": memoryKiB = number
            case "p": parallelism = number
            default: return nil
            }
        }
        guard let timeCost, let memoryKiB, let parallelism,
              timeCost > 0, timeCost <= OTPBackupFormat.maxTimeCost,
              memoryKiB > 0, memoryKiB <= OTPBackupFormat.maxMemoryKiB,
              parallelism > 0, parallelism <= OTPBackupFormat.maxParallelism,
              let salt = decodeBase64(String(parts[4])),
              let hash = decodeBase64(String(parts[5])) else { return nil }
        return PHCParameters(timeCost: timeCost, memoryKiB: memoryKiB,
                              parallelism: parallelism, salt: salt, hash: hash)
    }

    static func verifyPHC(candidate: String, encoded: String, password: String) throws -> Bool {
        guard let params = parsePHC(encoded) else {
            throw OTPImportFileError.invalidEncryptedFile
        }
        let derived = try OTPBackupCrypto.deriveKey(
            password: password, salt: params.salt,
            parameters: OTPBackupKDFParameters(timeCost: params.timeCost,
                                               memoryKiB: params.memoryKiB,
                                               parallelism: params.parallelism))
        return constantTimeEqual(derived.data, params.hash)
    }

    static func possibleHash(password: String, salt: String) throws -> String {
        let derived = try OTPBackupCrypto.deriveKey(
            password: password, salt: Data(salt.utf8),
            parameters: OTPBackupKDFParameters(timeCost: 2, memoryKiB: 19 * 1024, parallelism: 1))
        return base64NoPadding(derived.data)
    }

    // MARK: 编码

    static func decodeBase64(_ value: String) -> Data? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if let data = Data(base64Encoded: trimmed) { return data }
        var padded = trimmed
        let remainder = padded.count % 4
        if remainder != 0 { padded += String(repeating: "=", count: 4 - remainder) }
        return Data(base64Encoded: padded)
    }

    static func base64NoPadding(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "=", with: "")
    }

    static func constantTimeEqual(_ lhs: Data, _ rhs: Data) -> Bool {
        guard lhs.count == rhs.count else { return false }
        var difference: UInt8 = 0
        for index in lhs.indices { difference |= lhs[index] ^ rhs[index] }
        return difference == 0
    }
}
