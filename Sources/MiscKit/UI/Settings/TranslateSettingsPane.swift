import MiscKitCore
import SwiftUI

/// 翻译功能详情：引擎选择、离线模型下载与内存管理、关键词；剪贴板自动翻译属于翻译自己的配置。
struct TranslateSettingsPane: View {
    @Bindable var settings: AppSettings
    @Environment(\.appLanguage) private var appLanguage
    @State private var showDeleteConfirm = false

    private var modelStore: TranslationModelStore { .shared }
    private var runtime: LocalModelRuntime { .shared }

    private var engineBinding: Binding<TranslationEngineKind> {
        Binding(
            get: { TranslationEngineKind.effective(for: settings.translateEngine) },
            set: { kind in
                settings.translateEngine = kind.rawValue
                if kind == .system {
                    LocalModelRuntime.shared.unload()
                } else {
                    TranslationModelStore.shared.refreshAvailability()
                }
            })
    }

    var body: some View {
        let _ = appLanguage
        Form {
            if !TranslationPlatform.isAvailable {
                Section {
                    Label(L10n.Translation.requiresMacOS15, systemImage: "exclamationmark.triangle")
                        .font(Type.label)
                        .foregroundStyle(Theme.secondaryText)
                }
            }
            if TranslationPlatform.supportsLocalModel && TranslationPlatform.supportsSystemTranslation {
                engineSection
            }
            if TranslationPlatform.supportsLocalModel {
                modelSection
            }
            Section {
                FeatureKeywordEditor(toolID: .translate)
            } header: {
                FeatureKeywordSectionHeader(toolID: .translate)
            }
            Section(L10n.Translation.settingsSection) {
                Toggle(L10n.Translation.clipboardAutoToggle, isOn: $settings.translateClipboardAuto)
                    .toggleStyle(.switch)
                    .disabled(!TranslationPlatform.isAvailable)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .onAppear {
            modelStore.refreshAvailability()
        }
        .alert(L10n.Translation.Model.deleteConfirmTitle, isPresented: $showDeleteConfirm) {
            Button(L10n.Translation.Model.delete, role: .destructive) {
                modelStore.deleteModel()
            }
            Button(L10n.Common.cancel, role: .cancel) {}
        } message: {
            Text(L10n.Translation.Model.deleteConfirmMessage(
                TranslationByteFormat.string(TranslationModelSpec.current.downloadBytes)))
        }
    }

    // MARK: - 引擎

    private var engineSection: some View {
        Section {
            GitHubSegmentedControl(items: TranslationEngineKind.allCases,
                                   title: { $0.title },
                                   selection: engineBinding,
                                   expands: true)
            if engineBinding.wrappedValue == .system {
                Text(L10n.Translation.Engine.systemHint)
                    .font(Type.meta)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text(L10n.Translation.Engine.section)
        }
    }

    // MARK: - 离线模型

    private var modelSection: some View {
        Section(L10n.Translation.Model.section) {
            switch modelStore.phase {
            case .notInstalled:
                notInstalledRow
            case .downloading(let received, let total):
                downloadingRow(received: received, total: total)
            case .verifying:
                verifyingRow
            case .installed:
                installedRow
            case .failed(let message):
                failedRow(message: message)
            }
        }
    }

    private var notInstalledRow: some View {
        HStack(alignment: .center, spacing: Layout.Spacing.m) {
            modelIdentity(badge: L10n.Translation.Model.notInstalled,
                          tint: Theme.secondaryText,
                          fill: Theme.chipFill)
            Spacer(minLength: Layout.Spacing.s)
            TranslationPrimaryButton(title: L10n.Translation.Model.download,
                                     symbol: "arrow.down") {
                modelStore.download()
            }
        }
        .padding(.vertical, Layout.Spacing.xs)
    }

    private func downloadingRow(received: Int64, total: Int64) -> some View {
        let fraction = total > 0 ? min(1, max(0, Double(received) / Double(total))) : 0
        return VStack(alignment: .leading, spacing: Layout.Spacing.s) {
            HStack(alignment: .center, spacing: Layout.Spacing.s) {
                modelIdentity(badge: L10n.Translation.Model.statusDownloading,
                              tint: Theme.textBody,
                              fill: Theme.chipFill)
                Spacer(minLength: Layout.Spacing.s)
                Text("\(Int(fraction * 100))%")
                    .font(Type.meta.monospacedDigit())
                    .foregroundStyle(Theme.textBody)
            }
            progressBar(fraction: fraction)
            HStack(alignment: .center, spacing: Layout.Spacing.s) {
                Text(L10n.Translation.Model.progress(
                    TranslationByteFormat.string(received),
                    TranslationByteFormat.string(total)))
                    .font(Type.meta.monospacedDigit())
                    .foregroundStyle(Theme.secondaryText)
                Spacer(minLength: Layout.Spacing.s)
                TranslationTextButton(title: L10n.Translation.Model.cancel,
                                      symbol: "xmark") {
                    modelStore.cancelDownload()
                }
            }
        }
        .padding(.vertical, Layout.Spacing.xs)
    }

    private var verifyingRow: some View {
        HStack(spacing: Layout.Spacing.s) {
            Text(TranslationModelSpec.current.displayName)
                .font(Type.body.weight(.semibold))
                .foregroundStyle(Theme.rowText)
            Spacer(minLength: Layout.Spacing.s)
            ProgressView()
                .controlSize(.small)
            Text(L10n.Translation.Model.verifying)
                .font(Type.meta)
                .foregroundStyle(Theme.secondaryText)
        }
        .padding(.vertical, Layout.Spacing.xs)
    }

    private var installedRow: some View {
        VStack(alignment: .leading, spacing: Layout.Spacing.s) {
            modelIdentity(badge: L10n.Translation.Model.installed,
                          tint: Theme.successText,
                          fill: Theme.successFill)
            HStack(spacing: 6) {
                Circle()
                    .fill(runtime.isLoaded ? Theme.successText : Theme.decorationOnly)
                    .frame(width: 5, height: 5)
                    .accessibilityHidden(true)
                Text(runtime.isLoaded
                     ? L10n.Translation.Model.loaded(
                        TranslationByteFormat.string(TranslationModelSpec.current.approximateMemoryBytes))
                     : L10n.Translation.Model.unloaded)
                    .font(Type.meta)
                    .foregroundStyle(Theme.secondaryText)
            }
            HStack(spacing: Layout.Spacing.xs) {
                if runtime.isLoaded {
                    TranslationTextButton(title: L10n.Translation.Model.releaseMemory,
                                          symbol: "memorychip",
                                          enabled: !runtime.isBusy) {
                        runtime.unload()
                    }
                }
                Spacer(minLength: Layout.Spacing.s)
                TranslationTextButton(title: L10n.Translation.Model.delete,
                                      symbol: "trash",
                                      destructive: true,
                                      enabled: !runtime.isBusy) {
                    showDeleteConfirm = true
                }
            }
        }
        .padding(.vertical, Layout.Spacing.xs)
    }

    private func failedRow(message: String) -> some View {
        VStack(alignment: .leading, spacing: Layout.Spacing.s) {
            modelIdentity(badge: L10n.Translation.Model.notInstalled,
                          tint: Theme.secondaryText,
                          fill: Theme.chipFill)
            Text(message)
                .font(Type.meta)
                .foregroundStyle(Theme.errorText)
                .fixedSize(horizontal: false, vertical: true)
            TranslationPrimaryButton(title: L10n.Translation.retry,
                                     symbol: "arrow.clockwise") {
                modelStore.download()
            }
        }
        .padding(.vertical, Layout.Spacing.xs)
    }

    /// 模型名称 + 状态徽章 + 体积/许可信息，三处状态共用同一排版。
    private func modelIdentity(badge: String, tint: Color, fill: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(TranslationModelSpec.current.displayName)
                    .font(Type.body.weight(.semibold))
                    .foregroundStyle(Theme.rowText)
                TranslationStatusBadge(text: badge, tint: tint, fill: fill)
            }
            Text("\(TranslationByteFormat.string(TranslationModelSpec.current.downloadBytes)) · \(L10n.Translation.Model.license(TranslationModelSpec.current.licenseName))")
                .font(Type.meta)
                .foregroundStyle(Theme.secondaryText)
        }
    }

    private func progressBar(fraction: Double) -> some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Theme.chipFill)
                Capsule()
                    .fill(Theme.ink)
                    .frame(width: max(0, geometry.size.width * fraction))
            }
        }
        .frame(height: 5)
        .animation(TranslationMotion.animation(Layout.Motion.resize), value: fraction)
        .accessibilityHidden(true)
    }
}
