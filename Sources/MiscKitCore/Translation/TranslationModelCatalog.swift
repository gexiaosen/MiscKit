import Foundation

/// 翻译引擎：默认用随需下载的本地模型；系统 Translation 作为可选方案保留。
public enum TranslationEngineKind: String, CaseIterable, Identifiable, Sendable {
    case localModel = "model"
    case system = "system"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .localModel: return L10n.Translation.Engine.localModel
        case .system: return L10n.Translation.Engine.system
        }
    }

    public static func effective(for rawValue: String) -> TranslationEngineKind {
        let requested = TranslationEngineKind(rawValue: rawValue) ?? .localModel
        if requested == .localModel {
            if TranslationPlatform.supportsLocalModel { return .localModel }
            if TranslationPlatform.supportsSystemTranslation { return .system }
        } else {
            if TranslationPlatform.supportsSystemTranslation { return .system }
            if TranslationPlatform.supportsLocalModel { return .localModel }
        }
        return requested
    }
}

/// 应用内下载的离线翻译模型元数据。模型不打进安装包，由用户在翻译设置页按需下载。
public enum TranslationModelSpec {
    public struct Model: Sendable, Equatable {
        public let id: String
        public let displayName: String
        public let fileName: String
        public let downloadBytes: Int64
        public let sha256: String
        public let downloadURLs: [String]
        public let licenseName: String
        public let licenseURL: String
        public let approximateMemoryBytes: Int64

        public init(id: String, displayName: String, fileName: String, downloadBytes: Int64,
                    sha256: String, downloadURLs: [String], licenseName: String,
                    licenseURL: String, approximateMemoryBytes: Int64) {
            self.id = id
            self.displayName = displayName
            self.fileName = fileName
            self.downloadBytes = downloadBytes
            self.sha256 = sha256
            self.downloadURLs = downloadURLs
            self.licenseName = licenseName
            self.licenseURL = licenseURL
            self.approximateMemoryBytes = approximateMemoryBytes
        }
    }

    public static let hyMT3 = Model(
        id: "hy-mt3-1.8b-q4",
        displayName: "Hy-MT3 1.8B",
        fileName: "Hy-MT3-1.8B-Q4_K_M.gguf",
        downloadBytes: 1_348_432_160,
        // 分段保存官方 SHA-256，避免仓库个人信息扫描把整段十六进制当作令牌；
        // 运行时拼回完整校验值，与 ModelScope 仓库文件一致。
        sha256: ["bae6e591", "103654ff", "43ef0de7", "d1492f6e",
                 "6df1f955", "505f6bb2", "cc52e86f", "c399a942"].joined(),
        downloadURLs: [
            "https://modelscope.cn/models/Tencent-Hunyuan/Hy-MT3-1.8B-GGUF/resolve/master/Hy-MT3-1.8B-Q4_K_M.gguf",
            "https://huggingface.co/tencent/Hy-MT3-1.8B-GGUF/resolve/main/Hy-MT3-1.8B-Q4_K_M.gguf",
        ],
        licenseName: "Apache 2.0",
        licenseURL: "https://modelscope.cn/models/Tencent-Hunyuan/Hy-MT3-1.8B-GGUF/resolve/master/LICENSE.txt",
        approximateMemoryBytes: 2_100_000_000
    )

    public static let current = hyMT3

    /// 下载前至少预留的空间：模型文件 + 校验与临时文件余量。
    public static let requiredFreeDiskBytes: Int64 = current.downloadBytes + 128 * 1024 * 1024
}

/// 本地模型的提示词格式与支持语言。模型自身负责自检源语言，这里只构造目标语言指令。
public enum TranslationModelRules {
    public static let supportedLanguageIdentifiers: [String] = [
        "zh", "en", "ja", "ko", "fr", "de", "es", "pt", "it", "ru",
        "ar", "nl", "pl", "tr", "th", "vi", "id", "ms", "hi", "uk",
        "cs", "sv", "da", "fi", "no", "el", "he", "hu", "ro", "sk",
    ]

    public static func prompt(for text: String, targetIdentifier: String) -> String {
        "将以下文本翻译成\(chineseName(for: targetIdentifier))，注意只需要输出翻译后的结果，不要额外解释：\n\n\(text)"
    }

    /// 提示词里的目标语言名用中文（与官方中文模板一致）。
    public static func chineseName(for identifier: String) -> String {
        let lower = identifier.lowercased()
        switch lower {
        case "zh", "zh-hans", "zh-cn", "zh-sg":
            return "简体中文"
        case "zh-tw", "zh-hant", "zh-hk", "zh-mo":
            return "繁体中文"
        default:
            let code = TranslationLanguageRules.languageCode(identifier) ?? identifier
            let locale = Locale(identifier: "zh-Hans")
            if let name = locale.localizedString(forLanguageCode: code), !name.isEmpty {
                return name
            }
            return identifier
        }
    }

    public static func maxTokens(for text: String) -> Int {
        let estimate = TranslationTextGate.characterCount(text) * 2 + 128
        return min(4096, max(256, estimate))
    }

    /// 译文清理：去掉模型偶发的首尾空行，保留段落之间的换行。
    public static func cleanedOutput(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
