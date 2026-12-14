import CArgon2
import CryptoKit
import Foundation
import Security

/// 备份用到的密码学原语。所有敏感字节尽量只在局部变量里出现；
/// Swift 的 String / Data 复制不可控，所以这里只保证“我们主动清零的那一份”。
public enum OTPBackupCrypto {
    // MARK: 随机数

    public static func randomBytes(_ count: Int) throws -> Data {
        guard count > 0 else { return Data() }
        var bytes = [UInt8](repeating: 0, count: count)
        let status = bytes.withUnsafeMutableBytes { buffer in
            SecRandomCopyBytes(kSecRandomDefault, count, buffer.baseAddress!)
        }
        guard status == errSecSuccess else { throw OTPBackupError.encryptionFailed }
        return Data(bytes)
    }

    // MARK: Argon2id

    /// 用 Argon2id 派生 32 字节密钥。参数合法性由调用方先按文件头上限校验。
    public static func deriveKey(password: String, salt: Data,
                                 parameters: OTPBackupKDFParameters) throws -> SecretBytes {
        guard !password.isEmpty, !salt.isEmpty else { throw OTPBackupError.invalidPassword }
        guard parameters.timeCost > 0, parameters.memoryKiB > 0, parameters.parallelism > 0 else {
            throw OTPBackupError.invalidKDFParameters
        }

        var passwordBytes = Array(password.utf8)
        defer { wipe(&passwordBytes) }
        var saltBytes = Array(salt)
        defer { wipe(&saltBytes) }
        var output = [UInt8](repeating: 0, count: OTPBackupFormat.keyBytes)
        defer { wipe(&output) }

        let result: Int32 = passwordBytes.withUnsafeBytes { passwordBuffer in
            saltBytes.withUnsafeBytes { saltBuffer in
                output.withUnsafeMutableBytes { outputBuffer in
                    argon2id_hash_raw(parameters.timeCost,
                                      parameters.memoryKiB,
                                      parameters.parallelism,
                                      passwordBuffer.baseAddress,
                                      passwordBuffer.count,
                                      saltBuffer.baseAddress,
                                      saltBuffer.count,
                                      outputBuffer.baseAddress,
                                      outputBuffer.count)
                }
            }
        }
        guard result == 0 else { throw OTPBackupError.keyDerivationFailed }
        return SecretBytes(Data(output))
    }

    // MARK: AES-256-GCM

    public struct SealedBytes: Sendable, Equatable {
        public var nonce: Data
        public var tag: Data
        public var ciphertext: Data

        public init(nonce: Data, tag: Data, ciphertext: Data) {
            self.nonce = nonce
            self.tag = tag
            self.ciphertext = ciphertext
        }
    }

    public static func seal(_ plaintext: Data, key: SecretBytes) throws -> SealedBytes {
        guard key.count == OTPBackupFormat.keyBytes else { throw OTPBackupError.encryptionFailed }
        let nonceData = try randomBytes(OTPBackupFormat.nonceBytes)
        let nonce = try AES.GCM.Nonce(data: nonceData)
        let sealed = try AES.GCM.seal(plaintext, using: SymmetricKey(data: key.data), nonce: nonce)
        return SealedBytes(nonce: nonceData, tag: sealed.tag, ciphertext: sealed.ciphertext)
    }

    public static func open(ciphertext: Data, tag: Data, nonce: Data, key: SecretBytes) throws -> Data {
        guard key.count == OTPBackupFormat.keyBytes,
              nonce.count == OTPBackupFormat.nonceBytes,
              tag.count == OTPBackupFormat.tagBytes else {
            throw OTPBackupError.invalidEnvelope
        }
        do {
            let box = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: nonce),
                                            ciphertext: ciphertext,
                                            tag: tag)
            return try AES.GCM.open(box, using: SymmetricKey(data: key.data))
        } catch {
            throw OTPBackupError.authenticationFailed
        }
    }

    // MARK: 本地快照密钥

    /// 本机快照密钥单独放一个 Keychain service，和 OTP 的 vault 分开：
    /// `OTPStore.purgeOrphanSecrets` 只清理 OTP vault 里没人引用的条目，
    /// 备份密钥如果混在同一个 vault，会被当成孤儿删掉。
    public static var localKeyServiceForCurrentBundle: String {
        "\(KeychainSecretStore.serviceForCurrentBundle).backup"
    }

    public static let localKeyAccount = "local-snapshot-key.v1"

    /// 取本地 32 字节随机密钥；第一次用时生成并写入 Keychain。
    public static func localKey(store: KeychainSecretStore) throws -> SecretBytes {
        if let data = store.secret(for: localKeyAccount), data.count == OTPBackupFormat.keyBytes {
            return SecretBytes(data)
        }
        let data = try randomBytes(OTPBackupFormat.keyBytes)
        guard store.setSecret(data, for: localKeyAccount) else {
            throw OTPBackupError.keychainKeyWriteFailed
        }
        return SecretBytes(data)
    }

    private static func wipe(_ bytes: inout [UInt8]) {
        for index in bytes.indices { bytes[index] = 0 }
    }
}

/// 口令规则。不引 zxcvbn：只做可解释的字符集/长度/重复度估计，
/// 目标是挡住“12345678”这类一眼弱的，不假装能准确评估人类口令。
public enum OTPBackupPassword {
    public static let minimumLength = 8
    public static let maximumLength = 128

    public enum Strength: Int, Sendable, Comparable {
        case weak = 0
        case fair = 1
        case good = 2
        case strong = 3

        public static func < (lhs: Strength, rhs: Strength) -> Bool {
            lhs.rawValue < rhs.rawValue
        }

        public var label: String {
            switch self {
            case .weak: return L10n.OTP.Backup.strengthWeak
            case .fair: return L10n.OTP.Backup.strengthFair
            case .good: return L10n.OTP.Backup.strengthGood
            case .strong: return L10n.OTP.Backup.strengthStrong
            }
        }
    }

    /// 去首尾空白；内部空格保留。口令按字节送进 KDF，不做 Unicode 归一化：
    /// 归一化会让“看起来一样”的不同码点变成同一把钥匙，反而扩大碰撞面。
    public static func normalize(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func isPrintableASCII(_ raw: String) -> Bool {
        raw.unicodeScalars.allSatisfy { scalar in
            scalar.value >= 0x20 && scalar.value <= 0x7E
        }
    }

    public static func validate(_ raw: String) -> OTPBackupError? {
        let value = normalize(raw)
        guard value.count >= minimumLength, value.count <= maximumLength else {
            return .invalidPassword
        }
        guard isPrintableASCII(value) else { return .unsupportedPasswordCharacter }
        guard strength(value) >= .fair else { return .passwordTooWeak }
        return nil
    }

    /// 读取旧备份时只校验长度与字符集，不因为强度不足拒绝：
    /// 强度规则可能演进，旧文件必须还能用它的原口令打开。
    public static func validateForOpen(_ raw: String) -> OTPBackupError? {
        let value = normalize(raw)
        guard value.count >= minimumLength, value.count <= maximumLength else {
            return .invalidPassword
        }
        guard isPrintableASCII(value) else { return .unsupportedPasswordCharacter }
        return nil
    }

    public static func strength(_ raw: String) -> Strength {
        let value = normalize(raw)
        guard !value.isEmpty else { return .weak }
        var classes = 0
        if value.contains(where: { $0.isLowercase }) { classes += 1 }
        if value.contains(where: { $0.isUppercase }) { classes += 1 }
        if value.contains(where: { $0.isNumber }) { classes += 1 }
        if value.contains(where: { !$0.isLetter && !$0.isNumber && $0 != " " }) { classes += 1 }
        let unique = Set(value).count
        let length = value.count

        // 常见弱口令/纯重复直接判弱。只挡最明显的，不维护大字典。
        let lower = value.lowercased()
        let obvious = ["password", "12345678", "123456789", "qwerty", "abcdefgh", "11111111"]
        if obvious.contains(where: { lower.contains($0) }) { return .weak }
        if unique <= 2 { return .weak }

        let entropyBits = Double(length) * log2(Double(max(unique, 2)))
        if entropyBits < 36 || (classes == 1 && length < 12) { return .weak }
        if entropyBits < 60 || (classes <= 2 && length < 12) { return .fair }
        if entropyBits < 90 || length < 16 { return .good }
        return .strong
    }

    /// 6 词助记口令。词表 256 个，6 词约 48 bit；比 8 位随机密码好记，
    /// 也足够挡住离线暴力猜解里“低熵人类口令”那一类。
    public static func generatePassphrase(words count: Int = 6) -> String {
        var generator = SystemRandomNumberGenerator()
        return (0..<count).map { _ in wordList[Int.random(in: 0..<wordList.count, using: &generator)] }
            .joined(separator: " ")
    }

    /// 刻意只用小写、无重音、无空格的英文常用词；避免用户切换输入法才能输对。
    static let wordList: [String] = [
        "acorn", "amber", "anchor", "apple", "april", "arbor", "arch", "arrow",
        "aspen", "atlas", "autumn", "bacon", "badge", "baker", "bamboo", "banjo",
        "barn", "basil", "beach", "beacon", "bean", "bear", "beaver", "bell",
        "berry", "birch", "bird", "bison", "blanket", "blossom", "blue", "boat",
        "bolt", "bonus", "border", "bottle", "boulder", "branch", "brave", "bread",
        "breeze", "bridge", "bright", "brook", "broom", "brush", "bubble", "bucket",
        "bunny", "butter", "cabin", "cable", "cactus", "cake", "camel", "candle",
        "canoe", "canvas", "canyon", "carbon", "carpet", "carrot", "castle", "cedar",
        "cello", "chalk", "cherry", "chess", "chief", "chime", "circle", "citrus",
        "clam", "clay", "cliff", "clock", "cloud", "clover", "coast", "cobalt",
        "cocoa", "coffee", "comet", "compass", "copper", "coral", "cotton", "crane",
        "crater", "crayon", "creek", "cricket", "crown", "crystal", "cube", "daisy",
        "dance", "dawn", "delta", "denim", "desert", "dew", "diamond", "dolphin",
        "dove", "dragon", "drum", "dune", "eagle", "earth", "ebony", "echo",
        "eclipse", "edge", "elbow", "elder", "ember", "emerald", "engine", "estate",
        "evening", "fabric", "falcon", "fancy", "feather", "fern", "ferry", "field",
        "fig", "finch", "fire", "flame", "flannel", "flint", "flower", "flute",
        "forest", "fossil", "fountain", "fox", "frost", "fruit", "galaxy", "garden",
        "garnet", "gate", "gecko", "gem", "ginger", "glacier", "glass", "globe",
        "gold", "goose", "granite", "grape", "grass", "green", "grove", "harbor",
        "hazel", "heart", "hedge", "heron", "hill", "honey", "horizon", "horse",
        "house", "ice", "indigo", "iris", "island", "ivory", "jacket", "jade",
        "jasmine", "jewel", "jungle", "juniper", "kayak", "kettle", "kiwi", "knife",
        "koala", "lake", "lamp", "lantern", "leaf", "lemon", "lily", "lime",
        "linen", "lion", "lizard", "lobster", "lotus", "lunar", "magnet", "mango",
        "maple", "marble", "marsh", "meadow", "melon", "mesa", "metal", "meteor",
        "mint", "mirror", "mist", "moon", "moss", "mountain", "mouse", "mural",
        "music", "nectar", "needle", "nest", "night", "north", "nova", "nutmeg",
        "oak", "oasis", "ocean", "olive", "onyx", "opal", "orange", "orbit",
        "orchid", "otter", "owl", "paddle", "page", "palm", "panda", "paper",
        "parsley", "peach", "pearl", "pebble", "pepper", "petal", "piano", "pine",
        "pixel", "plains", "plum", "pond", "poppy", "prairie", "prism", "puppy",
        "quartz", "quill", "rabbit", "rain", "raven", "reed", "reef", "ribbon",
        "rice", "river", "robin", "rock", "rose", "ruby", "saddle", "sage",
        "salmon", "sand", "sapphire", "scarf", "sea", "seed", "shadow", "shell",
        "silver", "sky", "slate", "snow", "solar", "sparrow", "spice", "spring",
        "spruce", "star", "stone", "storm", "stream", "summer", "sun", "swan",
        "sweet", "table", "tapestry", "tea", "temple", "thistle", "thunder", "tiger",
        "timber", "topaz", "tower", "trail", "tree", "tulip", "turtle", "valley",
        "velvet", "violet", "walnut", "water", "west", "whale", "wheat", "willow",
        "wind", "winter", "wolf", "wood", "wool", "yarrow", "yellow", "zebra",
        "zephyr", "zinc",
    ]
}
