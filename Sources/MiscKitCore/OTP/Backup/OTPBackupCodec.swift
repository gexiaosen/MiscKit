import Foundation

/// 加密信封的编解码。文件头先校验，再派生密钥；
/// 这样未知版本或恶意 KDF 参数不会先吃掉 64 MiB 内存再报错。
public enum OTPBackupCodec {
    // MARK: 写入

    public static func sealLocal(payload: OTPBackupPayload, key: SecretBytes,
                                 revision: Int = 0) throws -> OTPBackupEnvelope {
        let plaintext = try encodePayload(payload)
        let sealed = try OTPBackupCrypto.seal(plaintext, key: key)
        return OTPBackupEnvelope(kdf: .keychain, kdfParameters: nil, salt: nil,
                                 nonce: sealed.nonce, tag: sealed.tag,
                                 ciphertext: sealed.ciphertext,
                                 createdAt: payload.createdAt, revision: revision)
    }

    public static func sealPortable(payload: OTPBackupPayload,
                                    password: String) throws -> OTPBackupEnvelope {
        if let error = OTPBackupPassword.validate(password) { throw error }
        let normalized = OTPBackupPassword.normalize(password)
        let salt = try OTPBackupCrypto.randomBytes(32)
        let parameters = OTPBackupKDFParameters.recommended
        let key = try OTPBackupCrypto.deriveKey(password: normalized, salt: salt,
                                                parameters: parameters)
        let plaintext = try encodePayload(payload)
        let sealed = try OTPBackupCrypto.seal(plaintext, key: key)
        return OTPBackupEnvelope(kdf: .argon2id, kdfParameters: parameters, salt: salt,
                                 nonce: sealed.nonce, tag: sealed.tag,
                                 ciphertext: sealed.ciphertext,
                                 createdAt: payload.createdAt, revision: 0)
    }

    // MARK: 读取

    public static func openLocal(envelope: OTPBackupEnvelope, key: SecretBytes) throws -> OTPBackupPayload {
        try validate(envelope)
        guard envelope.kdf == .keychain else { throw OTPBackupError.unsupportedFormat }
        let plaintext = try OTPBackupCrypto.open(ciphertext: envelope.ciphertext,
                                                 tag: envelope.tag,
                                                 nonce: envelope.nonce, key: key)
        return try decodePayload(plaintext)
    }

    public static func openPortable(envelope: OTPBackupEnvelope, password: String) throws -> OTPBackupPayload {
        try validate(envelope)
        guard envelope.kdf == .argon2id else { throw OTPBackupError.unsupportedFormat }
        guard let salt = envelope.salt, let parameters = envelope.kdfParameters else {
            throw OTPBackupError.invalidKDFParameters
        }
        guard OTPBackupPassword.validateForOpen(password) == nil else {
            throw OTPBackupError.invalidPassword
        }
        let normalized = OTPBackupPassword.normalize(password)
        let key = try OTPBackupCrypto.deriveKey(password: normalized, salt: salt,
                                                parameters: parameters)
        let plaintext = try OTPBackupCrypto.open(ciphertext: envelope.ciphertext,
                                                 tag: envelope.tag,
                                                 nonce: envelope.nonce, key: key)
        return try decodePayload(plaintext)
    }

    // MARK: 校验

    public static func validate(_ envelope: OTPBackupEnvelope) throws {
        guard envelope.format == OTPBackupFormat.identifier,
              envelope.version == OTPBackupFormat.version,
              envelope.payloadSchema == OTPBackupFormat.payloadSchema else {
            throw OTPBackupError.unsupportedFormat
        }
        guard envelope.nonce.count == OTPBackupFormat.nonceBytes,
              envelope.tag.count == OTPBackupFormat.tagBytes,
              !envelope.ciphertext.isEmpty,
              envelope.ciphertext.count <= OTPBackupFormat.maxFileBytes,
              envelope.revision >= 0 else {
            throw OTPBackupError.invalidEnvelope
        }
        switch envelope.kdf {
        case .keychain:
            guard envelope.salt == nil, envelope.kdfParameters == nil else {
                throw OTPBackupError.invalidEnvelope
            }
        case .argon2id:
            guard let salt = envelope.salt,
                  (OTPBackupFormat.minSaltBytes...OTPBackupFormat.maxSaltBytes).contains(salt.count),
                  let parameters = envelope.kdfParameters,
                  parameters.timeCost >= 1,
                  parameters.timeCost <= OTPBackupFormat.maxTimeCost,
                  parameters.memoryKiB >= 8,
                  parameters.memoryKiB <= OTPBackupFormat.maxMemoryKiB,
                  parameters.parallelism >= 1,
                  parameters.parallelism <= OTPBackupFormat.maxParallelism,
                  parameters.memoryKiB >= 8 * parameters.parallelism else {
                throw OTPBackupError.invalidKDFParameters
            }
        }
    }

    // MARK: JSON

    public static func encodePayload(_ payload: OTPBackupPayload) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .deferredToDate
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(payload)
    }

    public static func decodePayload(_ data: Data) throws -> OTPBackupPayload {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .deferredToDate
        do {
            let payload = try decoder.decode(OTPBackupPayload.self, from: data)
            guard payload.schema == OTPBackupFormat.payloadSchema else {
                throw OTPBackupError.unsupportedFormat
            }
            let all = payload.accounts + payload.trashed
            guard all.allSatisfy(\.isValid) else {
                throw OTPBackupError.invalidSecret
            }
            guard Set(all.map(\.account.id)).count == all.count else {
                throw OTPBackupError.corruptPayload
            }
            return payload
        } catch let error as OTPBackupError {
            throw error
        } catch {
            throw OTPBackupError.corruptPayload
        }
    }

    public static func encodeEnvelope(_ envelope: OTPBackupEnvelope) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .deferredToDate
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(envelope)
    }

    public static func decodeEnvelope(_ data: Data) throws -> OTPBackupEnvelope {
        guard data.count <= OTPBackupFormat.maxFileBytes else { throw OTPBackupError.fileTooLarge }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .deferredToDate
        do {
            return try decoder.decode(OTPBackupEnvelope.self, from: data)
        } catch {
            throw OTPBackupError.invalidEnvelope
        }
    }
}
