import Foundation

// MARK: - Translation

public extension L10n.Tools {
    enum Translate {
        public static var title: String { L10n.tr("tools.translate.title") }
        public static var entrySubtitle: String { L10n.tr("tools.translate.entrySubtitle") }
        public static func openWith(_ preview: String) -> String {
            L10n.format("tools.translate.openWith", preview)
        }
    }
}

public extension L10n {
    enum Translation {
        public enum Language {
            public static var simplifiedChinese: String { L10n.tr("translation.language.simplifiedChinese") }
            public static var traditionalChinese: String { L10n.tr("translation.language.traditionalChinese") }
            public static var autoDetect: String { L10n.tr("translation.language.autoDetect") }
        }

        public static var translating: String { L10n.tr("translation.translating") }
        public static var failed: String { L10n.tr("translation.failed") }
        public static func direction(_ source: String, _ target: String) -> String {
            L10n.format("translation.direction", source, target)
        }

        public static func failureMessage(_ kind: TranslationFailureKind) -> String {
            switch kind {
            case .unsupportedOS: return L10n.tr("translation.failure.unsupportedOS")
            case .unsupportedPair: return L10n.tr("translation.failure.unsupportedPair")
            case .sameLanguage: return L10n.tr("translation.failure.sameLanguage")
            case .textTooLong:
                return L10n.format("translation.failure.textTooLong", String(TranslationLimits.maxCharacters))
            case .nothingToTranslate: return L10n.tr("translation.failure.nothingToTranslate")
            case .notInstalled: return L10n.tr("translation.failure.notInstalled")
            case .modelNotInstalled: return L10n.tr("translation.failure.modelNotInstalled")
            case .modelFailed: return L10n.tr("translation.failure.modelFailed")
            case .cancelled: return L10n.tr("translation.failure.cancelled")
            case .failed: return L10n.tr("translation.failure.failed")
            }
        }

        public static var requiresMacOS15: String { L10n.tr("translation.requiresMacOS15") }
        public static var settingsSection: String { L10n.tr("translation.settingsSection") }
        public static var clipboardAutoToggle: String { L10n.tr("translation.clipboardAutoToggle") }
        public static var sourcePlaceholder: String { L10n.tr("translation.sourcePlaceholder") }
        public static var outputPlaceholder: String { L10n.tr("translation.outputPlaceholder") }
        public static var copyTranslation: String { L10n.tr("translation.copyTranslation") }
        public static var copied: String { L10n.tr("translation.copied") }
        public static var swap: String { L10n.tr("translation.swap") }
        public static var sourceLanguage: String { L10n.tr("translation.sourceLanguage") }
        public static var targetLanguage: String { L10n.tr("translation.targetLanguage") }
        public static var copyOriginal: String { L10n.tr("translation.copyOriginal") }
        public static var openInPage: String { L10n.tr("translation.openInPage") }
        public static var retry: String { L10n.tr("translation.retry") }
        public static var loadingModel: String { L10n.tr("translation.loadingModel") }

        public enum Engine {
            public static var section: String { L10n.tr("translation.engine.section") }
            public static var localModel: String { L10n.tr("translation.engine.localModel") }
            public static var system: String { L10n.tr("translation.engine.system") }
            public static var systemHint: String { L10n.tr("translation.engine.systemHint") }
            public static var requiresAppleSilicon: String { L10n.tr("translation.engine.requiresAppleSilicon") }
        }

        public enum Model {
            public static var section: String { L10n.tr("translation.model.section") }
            public static var notInstalled: String { L10n.tr("translation.model.notInstalled") }
            public static var download: String { L10n.tr("translation.model.download") }
            public static var cancel: String { L10n.tr("translation.model.cancel") }
            public static var downloading: String { L10n.tr("translation.model.downloading") }
            public static var statusDownloading: String { L10n.tr("translation.model.statusDownloading") }
            public static var verifying: String { L10n.tr("translation.model.verifying") }
            public static func progress(_ received: String, _ total: String) -> String {
                L10n.format("translation.model.downloadProgress", received, total)
            }
            public static var installed: String { L10n.tr("translation.model.installed") }
            public static func loaded(_ memory: String) -> String {
                L10n.format("translation.model.loaded", memory)
            }
            public static var unloaded: String { L10n.tr("translation.model.unloaded") }
            public static var releaseMemory: String { L10n.tr("translation.model.releaseMemory") }
            public static var delete: String { L10n.tr("translation.model.delete") }
            public static var deleteConfirmTitle: String { L10n.tr("translation.model.deleteConfirmTitle") }
            public static func deleteConfirmMessage(_ size: String) -> String {
                L10n.format("translation.model.deleteConfirmMessage", size)
            }
            public static func downloadFailed(_ message: String) -> String {
                L10n.format("translation.model.downloadFailed", message)
            }
            public static func diskFull(_ required: String) -> String {
                L10n.format("translation.model.diskFull", required)
            }
            public static var notInstalledTitle: String { L10n.tr("translation.model.notInstalledTitle") }
            public static func notInstalledBody(_ name: String, _ size: String) -> String {
                L10n.format("translation.model.notInstalledBody", name, size)
            }
            public static var openSettings: String { L10n.tr("translation.model.openSettings") }
            public static func license(_ name: String) -> String {
                L10n.format("translation.model.license", name)
            }
            public static var helperMissing: String { L10n.tr("translation.model.helperMissing") }
            public static var checksumMismatch: String { L10n.tr("translation.model.checksumMismatch") }
        }
    }
}
