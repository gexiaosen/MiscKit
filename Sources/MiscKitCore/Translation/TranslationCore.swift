import Foundation
import NaturalLanguage

/// 系统 Translation 框架从 macOS 15 起可用。macOS 14 不支持：工具注册表、面板入口与设置页
/// 都读同一个判断，不能各自写 `#available` 造成"卡片说能用、结果里没有"。
public enum TranslationPlatform {
    /// 随应用下载的 GGUF 模型只在 Apple Silicon 上提供；macOS 14 也可使用。
    public static var supportsLocalModel: Bool {
        #if arch(arm64)
        if #available(macOS 14.0, *) { return true }
        #endif
        return false
    }

    /// 系统 Translation 框架从 macOS 15 起可用。
    public static var supportsSystemTranslation: Bool {
        if #available(macOS 15.0, *) { return true }
        return false
    }

    /// 任一引擎可用就显示翻译入口，具体引擎由服务层按设置选择。
    public static var isAvailable: Bool {
        supportsLocalModel || supportsSystemTranslation
    }
}

public enum TranslationLimits {
    /// 剪贴板自动翻译与翻译页共用的单次文本上限。
    public static let maxCharacters = 2000
    /// 启动器结果行里最多展示的译文长度，保证单行不会把面板顶穿；完整译文仍在动作里。
    public static let inlineDetailCharacters = 300
    /// 结果行标题里的原文预览长度。
    public static let previewCharacters = 60
    /// 翻译页停止输入后延迟自动翻译的时长。
    public static let debounceMilliseconds = 300
    /// 剪贴板译文行在结果列表里的分数：低于精确应用/词典，高于"搜索文件"。
    public static let inlineRowScore = 90
    public static let inlineRowSortPriority = 3
}

public enum TranslationLanguageRules {
    /// 语言码（忽略地区/文字变体）：`zh-TW` → `zh`、`en-GB` → `en`。
    public static func languageCode(_ identifier: String?) -> String? {
        guard let identifier, !identifier.isEmpty else { return nil }
        return identifier
            .split(whereSeparator: { $0 == "-" || $0 == "_" })
            .first
            .map { String($0).lowercased() }
    }

    public static func isChinese(_ identifier: String?) -> Bool {
        languageCode(identifier) == "zh"
    }

    /// 只分「中文 / 英文 / 其他」三族；用来判断默认目标语言与是否同语种。
    public static func family(_ identifier: String?) -> String? {
        guard let code = languageCode(identifier) else { return nil }
        if code == "zh" { return "zh" }
        if code == "en" { return "en" }
        return code
    }

    public static func sameLanguage(_ lhs: String?, _ rhs: String?) -> Bool {
        guard let l = languageCode(lhs), let r = languageCode(rhs) else { return false }
        return l == r
    }

    /// 目标语言默认规则：非中文源 → 界面语言对应的中/英；源语言已等于界面语言时切到另一门。
    public static func defaultTargetIdentifier(for sourceIdentifier: String?,
                                               uiLanguage: ResolvedLanguage) -> String {
        let preferred = uiLanguage == .zhHans ? "zh" : "en"
        let fallback = preferred == "zh" ? "en" : "zh"
        guard let sourceFamily = family(sourceIdentifier) else { return preferred }
        if sourceFamily == preferred { return fallback }
        return preferred
    }

    /// 系统返回的标识做显示名：简繁中文按界面语言给出明确名称，其余交给 Foundation 的本地化名称。
    public static func displayName(for identifier: String, language: ResolvedLanguage) -> String {
        switch identifier.lowercased() {
        case "zh", "zh-hans", "zh-cn", "zh-sg":
            return L10n.Translation.Language.simplifiedChinese
        case "zh-tw", "zh-hant", "zh-hk", "zh-mo":
            return L10n.Translation.Language.traditionalChinese
        default:
            let code = languageCode(identifier) ?? identifier
            let locale = Locale(identifier: language.locale.identifier)
            // 优先用不带地区的语言名，避免菜单里出现「阿拉伯语（阿拉伯联合酋长国）」这类长串。
            if let name = locale.localizedString(forLanguageCode: code), !name.isEmpty {
                return name
            }
            if let name = locale.localizedString(forIdentifier: identifier), !name.isEmpty {
                return name
            }
            return identifier
        }
    }
}

public enum TranslationTextGate {
    public static func trimmed(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 剪贴板自动翻译的门槛：过滤 URL、路径、邮箱、纯数字和明显的 JSON/数组文本，
    /// 至少要有两个字母（含汉字）才当作自然语言。多行段落允许通过。
    public static func looksTranslatable(_ raw: String) -> Bool {
        let text = trimmed(raw)
        guard !text.isEmpty, text.count <= TranslationLimits.maxCharacters else { return false }
        let lower = text.lowercased()
        let schemePrefixes = ["http://", "https://", "www.", "ftp://", "file://", "mailto:"]
        if schemePrefixes.contains(where: { lower.hasPrefix($0) }) { return false }
        if lower.contains("://") && !text.contains(where: \.isWhitespace) { return false }
        if lower.hasPrefix("/") || lower.hasPrefix("~/") || lower.hasPrefix("./") || lower.hasPrefix("../") {
            return false
        }
        if !text.contains(where: \.isWhitespace), text.contains("@"), text.contains(".") {
            return false
        }
        if (text.hasPrefix("{") && text.hasSuffix("}")) || (text.hasPrefix("[") && text.hasSuffix("]")) {
            return false
        }
        let letterCount = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
        guard letterCount >= 2 else { return false }
        return true
    }

    /// 用 NaturalLanguage 给默认目标语言一个本地判断，不需要系统翻译会话参与。
    public static func detectLanguageIdentifier(_ raw: String) -> String? {
        let text = trimmed(raw)
        guard !text.isEmpty else { return nil }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let rawID = recognizer.dominantLanguage?.rawValue else { return nil }
        switch rawID.lowercased() {
        case "zh-hans", "zh-cn", "zh-sg":
            return "zh"
        case "zh-hant", "zh-tw", "zh-hk":
            return "zh-TW"
        default:
            return rawID
        }
    }

    /// 结果行标题里的原文预览：折叠换行与多余空白并截断。
    public static func preview(_ raw: String, limit: Int = TranslationLimits.previewCharacters) -> String {
        let collapsed = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard collapsed.count > limit else { return collapsed }
        return String(collapsed.prefix(limit)) + "…"
    }

    /// 结果行正文里的译文：保留段落换行，超出上限后省略并提示去翻译页看全文。
    public static func inlineDetail(_ raw: String, limit: Int = TranslationLimits.inlineDetailCharacters) -> String {
        let text = trimmed(raw)
        guard text.count > limit else { return text }
        let head = String(text.prefix(limit)).trimmingCharacters(in: .whitespacesAndNewlines)
        return head + "…"
    }

    public static func exceedsLimit(_ raw: String) -> Bool {
        trimmed(raw).count > TranslationLimits.maxCharacters
    }

    public static func characterCount(_ raw: String) -> Int {
        trimmed(raw).count
    }

    /// 给异步译文行一个与内容绑定、样式切换时仍稳定的 key。
    public static func stableKey(_ text: String) -> String {
        var hash: UInt64 = 1469598103934665603
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return String(hash, radix: 16)
    }
}

public struct TranslationOutcome: Equatable, Sendable {
    public let translatedText: String
    public let sourceIdentifier: String
    public let targetIdentifier: String

    public init(translatedText: String, sourceIdentifier: String, targetIdentifier: String) {
        self.translatedText = translatedText
        self.sourceIdentifier = sourceIdentifier
        self.targetIdentifier = targetIdentifier
    }
}

public enum TranslationFailureKind: String, Equatable, Sendable {
    case unsupportedOS
    case unsupportedPair
    case sameLanguage
    case textTooLong
    case nothingToTranslate
    case notInstalled
    case modelNotInstalled
    case modelFailed
    case cancelled
    case failed
}

public struct TranslationFailure: Error, LocalizedError, Equatable, Sendable {
    public let kind: TranslationFailureKind

    public init(kind: TranslationFailureKind) {
        self.kind = kind
    }

    public var message: String { L10n.Translation.failureMessage(kind) }
    public var errorDescription: String? { message }
}