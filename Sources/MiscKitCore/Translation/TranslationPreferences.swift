import Foundation
import Observation

/// 翻译功能自己的持久设置：`Features/translate/settings.json`。
/// 旧版放在标准设置域里的 `settings.translateEngine` / `settings.translateClipboardAuto`
/// 首次加载时一次性迁入并删除旧键（写盘成功才删）。
@MainActor
@Observable
public final class TranslationPreferences {
    public static let shared = TranslationPreferences(
        storage: FeatureStorage.standard(for: .translate), legacyDefaults: .standard)

    public static let engineKey = "settings.translateEngine"
    public static let clipboardAutoKey = "settings.translateClipboardAuto"

    @ObservationIgnored private let settings: FeatureSettings
    /// 引擎：本地下载模型（默认）或系统 Translation 框架。
    public var engine: String {
        didSet { settings.set(Self.engineKey, string: engine) }
    }
    /// 剪贴板自动翻译开关（主开关仍在启动器设置 `prefillFromClipboard`）。
    public var clipboardAuto: Bool {
        didSet { settings.set(Self.clipboardAutoKey, bool: clipboardAuto) }
    }

    public init(storage: FeatureStorage, legacyDefaults: UserDefaults? = nil) {
        let settings = storage.settings(legacyDefaults: legacyDefaults,
                                        legacyKeys: [Self.engineKey, Self.clipboardAutoKey])
        self.settings = settings
        let defaultEngine = TranslationPlatform.supportsLocalModel
            ? TranslationEngineKind.localModel.rawValue
            : TranslationEngineKind.system.rawValue
        self.engine = settings.string(Self.engineKey, default: defaultEngine)
        self.clipboardAuto = settings.bool(Self.clipboardAutoKey, default: true)
    }
}
