import Foundation
import Testing

@testable import MiscKitCore

@Suite("翻译：文本门槛、语言规则与剪贴板译文")
struct TranslationTests {
    @Test("像自然语言的文本才自动翻译，URL、路径、邮箱、数字和 JSON 不触发")
    func textGateFiltersNonLanguage() {
        #expect(TranslationTextGate.looksTranslatable("Hello world"))
        #expect(TranslationTextGate.looksTranslatable("你好，世界"))
        #expect(TranslationTextGate.looksTranslatable("  Hello\n\nWorld  "))
        #expect(TranslationTextGate.looksTranslatable("这是第一段。\n这是第二段，多行长文本也要能翻。"))

        #expect(!TranslationTextGate.looksTranslatable(""))
        #expect(!TranslationTextGate.looksTranslatable("   \n  "))
        #expect(!TranslationTextGate.looksTranslatable("https://example.com/a/b"))
        #expect(!TranslationTextGate.looksTranslatable("www.example.com"))
        #expect(!TranslationTextGate.looksTranslatable("/usr/local/bin/swift"))
        #expect(!TranslationTextGate.looksTranslatable("~/Documents/note.md"))
        #expect(!TranslationTextGate.looksTranslatable("eason@example.com"))
        #expect(!TranslationTextGate.looksTranslatable("1234567890"))
        #expect(!TranslationTextGate.looksTranslatable("{\"hello\": \"world\"}"))
        #expect(!TranslationTextGate.looksTranslatable("[1, 2, 3]"))
        #expect(!TranslationTextGate.looksTranslatable("a"))
        #expect(!TranslationTextGate.looksTranslatable(String(repeating: "字", count: TranslationLimits.maxCharacters + 1)))
    }

    @Test("预览折叠换行并截断；行内译文保留段落")
    func previewAndInlineDetail() {
        let multiline = "第一行\n\n第二行   和   空格"
        #expect(TranslationTextGate.preview(multiline) == "第一行 第二行 和 空格")
        let long = String(repeating: "a", count: TranslationLimits.previewCharacters + 5)
        let preview = TranslationTextGate.preview(long)
        #expect(preview.count == TranslationLimits.previewCharacters + 1)
        #expect(preview.hasSuffix("…"))

        let short = "Line 1\nLine 2"
        #expect(TranslationTextGate.inlineDetail(short) == short)
        let huge = String(repeating: "x", count: TranslationLimits.inlineDetailCharacters + 30)
        let detail = TranslationTextGate.inlineDetail(huge)
        #expect(detail.count == TranslationLimits.inlineDetailCharacters + 1)
        #expect(detail.hasSuffix("…"))
    }

    @Test("字数按去首尾空白计，上限边界正确")
    func lengthLimit() {
        let exactly = String(repeating: "a", count: TranslationLimits.maxCharacters)
        #expect(!TranslationTextGate.exceedsLimit(exactly))
        #expect(TranslationTextGate.exceedsLimit(exactly + "b"))
        #expect(!TranslationTextGate.exceedsLimit("  " + exactly + "\n"))
        #expect(TranslationTextGate.characterCount("  hello  ") == 5)
    }

    @Test("目标语言默认跟随界面，源等于界面语言时切到另一门")
    func defaultTargetLanguage() {
        #expect(TranslationLanguageRules.defaultTargetIdentifier(for: "zh-Hans", uiLanguage: .zhHans) == "en")
        #expect(TranslationLanguageRules.defaultTargetIdentifier(for: "en", uiLanguage: .zhHans) == "zh")
        #expect(TranslationLanguageRules.defaultTargetIdentifier(for: "ja", uiLanguage: .zhHans) == "zh")
        #expect(TranslationLanguageRules.defaultTargetIdentifier(for: nil, uiLanguage: .zhHans) == "zh")
        #expect(TranslationLanguageRules.defaultTargetIdentifier(for: "zh-TW", uiLanguage: .en) == "en")
        #expect(TranslationLanguageRules.defaultTargetIdentifier(for: "en-GB", uiLanguage: .en) == "zh")
        #expect(TranslationLanguageRules.defaultTargetIdentifier(for: "ja", uiLanguage: .en) == "en")
        #expect(TranslationLanguageRules.defaultTargetIdentifier(for: nil, uiLanguage: .en) == "en")
    }

    @Test("同语种判断忽略地区与文字变体；简繁中文不视为同一门")
    func languageRules() {
        #expect(TranslationLanguageRules.languageCode("zh-Hans-CN") == "zh")
        #expect(TranslationLanguageRules.languageCode("en_GB") == "en")
        #expect(TranslationLanguageRules.languageCode(nil) == nil)
        #expect(TranslationLanguageRules.isChinese("zh-TW"))
        #expect(!TranslationLanguageRules.isChinese("ja"))
        #expect(TranslationLanguageRules.sameLanguage("zh-Hans", "zh-TW"))
        #expect(TranslationLanguageRules.sameLanguage("en", "en-GB"))
        #expect(!TranslationLanguageRules.sameLanguage("en", "zh"))
        #expect(!TranslationLanguageRules.sameLanguage(nil, "en"))
        #expect(TranslationLanguageRules.family("zh-Hant") == "zh")
        #expect(TranslationLanguageRules.family("fr") == "fr")
    }

    @Test("语言显示名：简繁中文按界面语言命名，其余非空")
    func languageDisplayNames() {
        L10n.withLanguage(.zhHans) {
            #expect(TranslationLanguageRules.displayName(for: "zh-Hans", language: .zhHans) == "简体中文")
            #expect(TranslationLanguageRules.displayName(for: "zh-TW", language: .zhHans) == "繁體中文")
            #expect(!TranslationLanguageRules.displayName(for: "en", language: .zhHans).isEmpty)
        }
        L10n.withLanguage(.en) {
            #expect(TranslationLanguageRules.displayName(for: "zh", language: .en) == "Simplified Chinese")
            #expect(TranslationLanguageRules.displayName(for: "zh-Hant", language: .en) == "Traditional Chinese")
            #expect(!TranslationLanguageRules.displayName(for: "ja", language: .en).isEmpty)
        }
    }

    @Test("稳定 key 与输入绑定且随内容变化")
    func stableKey() {
        #expect(TranslationTextGate.stableKey("hello") == TranslationTextGate.stableKey("hello"))
        #expect(TranslationTextGate.stableKey("hello") != TranslationTextGate.stableKey("hello!"))
        #expect(!TranslationTextGate.stableKey("").isEmpty)
    }

    @Test("所有失败类型在中英文下都有非空提示")
    func failureMessages() {
        let kinds: [TranslationFailureKind] = [
            .unsupportedOS, .unsupportedPair, .sameLanguage, .textTooLong,
            .nothingToTranslate, .notInstalled, .modelNotInstalled, .modelFailed,
            .cancelled, .failed,
        ]
        L10n.withLanguage(.zhHans) {
            for kind in kinds {
                let message = L10n.Translation.failureMessage(kind)
                #expect(!message.isEmpty)
                if kind == .textTooLong {
                    #expect(message.contains(String(TranslationLimits.maxCharacters)))
                }
            }
        }
        L10n.withLanguage(.en) {
            for kind in kinds {
                let message = L10n.Translation.failureMessage(kind)
                #expect(!message.isEmpty)
                if kind == .textTooLong {
                    #expect(message.contains(String(TranslationLimits.maxCharacters)))
                }
            }
        }
    }

    @Test("剪贴板自动翻译：接受多行长文，拒绝旧内容、自己复制的与代码")
    func clipboardTranslationGate() {
        let multiline = "First paragraph.\n\nSecond paragraph with more words."
        #expect(ClipboardTranslation.textToUse(.init(text: multiline, age: 1, isOurOwnCopy: false, barIsInitial: true)) == multiline)
        let long = String(repeating: "你好世界。", count: 100)
        #expect(ClipboardTranslation.textToUse(.init(text: long, age: 1, isOurOwnCopy: false, barIsInitial: true)) == long)
        #expect(ClipboardTranslation.textToUse(.init(text: "hello", age: 6, isOurOwnCopy: false, barIsInitial: true)) == nil)
        #expect(ClipboardTranslation.textToUse(.init(text: "hello", age: 1, isOurOwnCopy: true, barIsInitial: true)) == nil)
        #expect(ClipboardTranslation.textToUse(.init(text: "hello", age: 1, isOurOwnCopy: false, barIsInitial: false)) == nil)
        #expect(ClipboardTranslation.textToUse(.init(text: "https://example.com", age: 1, isOurOwnCopy: false, barIsInitial: true)) == nil)
        #expect(ClipboardTranslation.textToUse(.init(text: "{\"a\": 1}", age: 1, isOurOwnCopy: false, barIsInitial: true)) == nil)
        #expect(ClipboardTranslation.textToUse(.init(text: String(repeating: "字", count: TranslationLimits.maxCharacters + 1), age: 1, isOurOwnCopy: false, barIsInitial: true)) == nil)
        // 单行短句继续走预填输入条，不进入剪贴板卡片。
        #expect(ClipboardTranslation.maxCharacters == TranslationLimits.maxCharacters)
    }

    @Test("本地模型元数据：文件名、体积、哈希与下载源完整")
    func modelSpec() {
        let model = TranslationModelSpec.current
        #expect(model.id == "hy-mt3-1.8b-q4")
        #expect(model.fileName.hasSuffix(".gguf"))
        #expect(model.downloadBytes == 1_348_432_160)
        #expect(model.sha256.count == 64)
        #expect(model.sha256.allSatisfy { $0.isHexDigit })
        #expect(model.downloadURLs.count >= 2)
        #expect(model.downloadURLs.allSatisfy { $0.hasPrefix("https://") })
        #expect(model.licenseName == "Apache 2.0")
        #expect(TranslationModelSpec.requiredFreeDiskBytes > model.downloadBytes)
        #expect(TranslationModelSpec.current == model)
    }

    @Test("本地模型提示词与目标语言名：中英简繁与最大输出长度")
    func modelRules() {
        #expect(TranslationModelRules.chineseName(for: "zh") == "简体中文")
        #expect(TranslationModelRules.chineseName(for: "zh-Hans") == "简体中文")
        #expect(TranslationModelRules.chineseName(for: "zh-TW") == "繁体中文")
        #expect(TranslationModelRules.chineseName(for: "en") == "英语")
        #expect(!TranslationModelRules.chineseName(for: "ja").isEmpty)
        #expect(TranslationModelRules.prompt(for: "Hello", targetIdentifier: "zh")
            == "将以下文本翻译成简体中文，注意只需要输出翻译后的结果，不要额外解释：\n\nHello")
        #expect(TranslationModelRules.prompt(for: "你好", targetIdentifier: "en")
            == "将以下文本翻译成英语，注意只需要输出翻译后的结果，不要额外解释：\n\n你好")

        let supported = TranslationModelRules.supportedLanguageIdentifiers
        #expect(Set(supported).count == supported.count)
        #expect(supported.contains("zh"))
        #expect(supported.contains("en"))
        #expect(supported.contains("ja"))
        #expect(supported.count >= 20)

        #expect(TranslationModelRules.maxTokens(for: "hi") == 256)
        #expect(TranslationModelRules.maxTokens(for: String(repeating: "a", count: 500)) == 1128)
        #expect(TranslationModelRules.maxTokens(for: String(repeating: "a", count: 2000)) == 4096)
        #expect(TranslationModelRules.cleanedOutput("  line1\nline2\n\n") == "line1\nline2")
    }

    @Test("翻译引擎标题与模型文案在中英文下都有内容")
    func engineAndModelCopy() {
        for language in [ResolvedLanguage.zhHans, .en] {
            L10n.withLanguage(language) {
                for kind in TranslationEngineKind.allCases {
                    #expect(!kind.title.isEmpty)
                }
                #expect(!L10n.Translation.Engine.systemHint.isEmpty)
                #expect(!L10n.Translation.Model.notInstalled.isEmpty)
                #expect(!L10n.Translation.Model.download.isEmpty)
                #expect(!L10n.Translation.Model.downloading.isEmpty)
                #expect(!L10n.Translation.Model.statusDownloading.isEmpty)
                #expect(!L10n.Translation.Model.verifying.isEmpty)
                #expect(!L10n.Translation.Model.installed.isEmpty)
                #expect(!L10n.Translation.Model.unloaded.isEmpty)
                #expect(!L10n.Translation.Model.releaseMemory.isEmpty)
                #expect(!L10n.Translation.Model.delete.isEmpty)
                #expect(!L10n.Translation.Model.deleteConfirmTitle.isEmpty)
                #expect(!L10n.Translation.Model.downloadFailed("x").isEmpty)
                #expect(!L10n.Translation.Model.diskFull("1.3 GB").isEmpty)
                #expect(!L10n.Translation.Model.notInstalledTitle.isEmpty)
                #expect(!L10n.Translation.Model.notInstalledBody("Hy-MT3 1.8B", "1.3 GB").isEmpty)
                #expect(!L10n.Translation.Model.openSettings.isEmpty)
                #expect(!L10n.Translation.Model.helperMissing.isEmpty)
                #expect(!L10n.Translation.Model.checksumMismatch.isEmpty)
                #expect(!L10n.Translation.loadingModel.isEmpty)
            }
        }
    }

    @Test("翻译工具：空参数进入口行，带参数剥出原文交给翻译页")
    @MainActor
    func translateToolSeeding() throws {
        let suite = "TranslationTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let store = FeatureKeywordStore(defaults: defaults, externalOwner: { _ in nil })
        let tool = TranslateTool(keywordStore: store)
        #expect(tool.id == .translate)
        #expect(tool.seed(from: "翻译 hello world") == "hello world")
        #expect(tool.seed(from: "translate 你好") == "你好")
        #expect(tool.seed(from: "翻译") == "")
        #expect(tool.seed(from: "hello") == nil)
    }
}
