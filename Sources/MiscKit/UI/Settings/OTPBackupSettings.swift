import AppKit
import MiscKitCore
import SwiftUI
import UniformTypeIdentifiers

/// OTP 自己的管理页：备份与恢复属于 OTP 功能专属配置，只从「设置 → 功能 → OTP → 管理」进入。
struct OTPSettingsPane: View {
    @Bindable var settings: AppSettings

    var body: some View {
        let settings = OTPStore.shared
        Form {
            Section {
                FeatureKeywordEditor(toolID: .otp)
            } header: {
                FeatureKeywordSectionHeader(toolID: .otp)
            }
            Section(L10n.OTP.Backup.title) {
                OTPBackupSettingsContent(settings: settings)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}

/// OTP 备份区的具体内容。只负责把用户的选择交给 `OTPBackupManager`，
/// 加密、落盘、两阶段恢复都在 Core 里，视图不碰密钥。
struct OTPBackupSettingsContent: View {
    @Bindable var settings: OTPStore
    @State private var sheet: BackupSheet?
    @State private var errorMessage: String?
    @State private var statusMessage: String?

    @State private var manager = OTPBackupManager.shared
    @State private var otpStore = OTPStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: Layout.Spacing.s) {
            Toggle(L10n.OTP.Backup.autoSnapshot, isOn: $settings.backupEnabled)
                .toggleStyle(.inkSwitch)
            Text(L10n.OTP.Backup.autoSnapshotDetail)
                .font(Type.meta)
                .foregroundStyle(Theme.secondaryText)

            HStack(spacing: Layout.Spacing.s) {
                Text(lastSnapshotText)
                    .font(Type.meta)
                    .foregroundStyle(Theme.secondaryText)
                Spacer()
                MKButton(title: L10n.OTP.Backup.snapshotNow, kind: .secondary) {
                    Task { await takeSnapshot() }
                }
                .disabled(manager.isWorking)
            }

            if let url = manager.lastConflictURL {
                Text(L10n.OTP.Backup.snapshotConflict(url.lastPathComponent))
                    .font(Type.meta)
                    .foregroundStyle(Theme.warningText)
            }
            if let statusMessage {
                Text(statusMessage)
                    .font(Type.meta)
                    .foregroundStyle(Theme.secondaryText)
            }

            Divider()

            HStack(spacing: Layout.Spacing.s) {
                MKButton(title: L10n.OTP.Backup.export, kind: .secondary) { chooseExport() }
                    .disabled(manager.isWorking || otpStore.allAccounts.isEmpty)
                MKButton(title: L10n.OTP.Backup.restore, kind: .secondary) { chooseRestore() }
                    .disabled(manager.isWorking)
                MKButton(title: L10n.OTP.Backup.restoreLastGood, kind: .secondary) {
                    restoreLastGood()
                }
                .disabled(manager.isWorking || !manager.lastGoodExists)
                if manager.isWorking {
                    ProgressView().controlSize(.small)
                }
            }
            Text(L10n.OTP.Backup.exportDetail + " " + L10n.OTP.Backup.restoreDetail)
                .font(Type.meta)
                .foregroundStyle(Theme.secondaryText)
            Text(L10n.OTP.Backup.backupContains)
                .font(Type.meta)
                .foregroundStyle(Theme.secondaryText)
            if otpStore.allAccounts.isEmpty {
                Text(L10n.OTP.Backup.noAccounts)
                    .font(Type.meta)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .padding(.vertical, Layout.Spacing.xs)
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .exportPassword(let url):
                BackupPasswordSheet(mode: .export) { password in
                    beginExport(to: url, password: password)
                } onCancel: {
                    self.sheet = nil
                }
            case .restorePassword(let url):
                BackupPasswordSheet(mode: .restore) { password in
                    beginRestore(from: url, password: password)
                } onCancel: {
                    self.sheet = nil
                }
            case .preview(let box):
                BackupPreviewSheet(loaded: box.loaded) { restoreTrash, applyDrift, choices in
                    finishRestore(box.loaded, restoreTrash: restoreTrash,
                                  applyDrift: applyDrift, choices: choices)
                } onCancel: {
                    self.sheet = nil
                }
            }
        }
        .alert(L10n.OTP.Backup.errorTitle, isPresented: errorBinding) {
            Button(L10n.Common.ok) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
        .onAppear { manager.refreshStatus() }
    }

    private var lastSnapshotText: String {
        guard let date = manager.lastSnapshotAt else { return L10n.OTP.Backup.never }
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return L10n.OTP.Backup.lastSnapshot(formatter.string(from: date))
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }

    private func takeSnapshot() async {
        await manager.snapshotNow(force: true)
        if let error = manager.lastError {
            errorMessage = error
        } else {
            statusMessage = L10n.OTP.Backup.snapshotDone
        }
    }

    private func chooseExport() {
        let panel = NSSavePanel()
        panel.title = L10n.OTP.Backup.chooseExport
        panel.nameFieldStringValue = OTPBackupFileStore().exportFileName()
        panel.allowedContentTypes = [backupType]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        sheet = .exportPassword(url)
    }

    private func restoreLastGood() {
        Task { @MainActor in
            guard await confirmBiometrics(reason: L10n.OTP.Backup.touchIDReasonRestore) else { return }
            do {
                let loaded = try await manager.loadLastGood()
                sheet = .preview(LoadedBackup(loaded: loaded))
            } catch {
                errorMessage = manager.lastError ?? error.localizedDescription
            }
        }
    }

    private func chooseRestore() {
        let panel = NSOpenPanel()
        panel.title = L10n.OTP.Backup.chooseBackup
        panel.allowedContentTypes = [backupType]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        sheet = .restorePassword(url)
    }

    private var backupType: UTType {
        UTType(filenameExtension: "mkbak") ?? .data
    }

    private func beginExport(to url: URL, password: String) {
        sheet = nil
        Task { @MainActor in
            guard await confirmBiometrics(reason: L10n.OTP.Backup.touchIDReasonExport) else { return }
            do {
                try await manager.export(to: url, password: password)
                statusMessage = L10n.OTP.Backup.exportDone
            } catch {
                errorMessage = manager.lastError ?? error.localizedDescription
            }
        }
    }

    private func beginRestore(from url: URL, password: String) {
        sheet = nil
        Task { @MainActor in
            guard await confirmBiometrics(reason: L10n.OTP.Backup.touchIDReasonRestore) else { return }
            do {
                let loaded = try await manager.loadBackup(from: url, password: password)
                // 密码 sheet 刚关，给 SwiftUI 一点时间再弹预览，避免两个 sheet 打架。
                try? await Task.sleep(for: .milliseconds(250))
                sheet = .preview(LoadedBackup(loaded: loaded))
            } catch {
                errorMessage = manager.lastError ?? error.localizedDescription
            }
        }
    }

    private func finishRestore(_ loaded: OTPBackupLoaded, restoreTrash: Bool,
                               applyDrift: Bool,
                               choices: [UUID: OTPBackupConflictChoice]) {
        let outcome = manager.restore(loaded, restoreTrash: restoreTrash,
                                      applyDriftOffset: applyDrift, choices: choices)
        sheet = nil
        if let failure = outcome.failure {
            errorMessage = failure
            return
        }
        statusMessage = L10n.OTP.Backup.restored(outcome.addedActive + outcome.addedTrash,
                                                 outcome.replaced, outcome.keptLocal)
    }

    private func confirmBiometrics(reason: String) async -> Bool {
        guard OTPBackupBiometrics.isAvailable else {
            errorMessage = L10n.OTP.Backup.authUnavailable
            return false
        }
        return await OTPBackupBiometrics.authenticate(reason: reason)
    }
}

private struct LoadedBackup: Identifiable {
    let id = UUID()
    let loaded: OTPBackupLoaded
}

private enum BackupSheet: Identifiable {
    case exportPassword(URL)
    case restorePassword(URL)
    case preview(LoadedBackup)

    var id: String {
        switch self {
        case .exportPassword(let url): return "export-\(url.path)"
        case .restorePassword(let url): return "restore-\(url.path)"
        case .preview(let box): return "preview-\(box.id.uuidString)"
        }
    }
}

private struct BackupPasswordSheet: View {
    enum Mode { case export, restore }

    let mode: Mode
    let onSubmit: (String) -> Void
    let onCancel: () -> Void

    @State private var password = ""
    @State private var confirmation = ""
    @State private var errorText: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Layout.Spacing.m) {
            Text(mode == .export ? L10n.OTP.Backup.passwordTitleExport
                 : L10n.OTP.Backup.passwordTitleRestore)
                .font(Type.panel)

            MKTextField(text: $password,
                        placeholder: L10n.OTP.Backup.passwordPlaceholder,
                        label: L10n.OTP.Backup.passwordPlaceholder,
                        isSecure: true,
                        onSubmit: submit)
            if mode == .export {
                MKTextField(text: $confirmation,
                            placeholder: L10n.OTP.Backup.confirmPlaceholder,
                            label: L10n.OTP.Backup.confirmPlaceholder,
                            isSecure: true,
                            onSubmit: submit)
                HStack {
                    Text(L10n.OTP.Backup.strength(OTPBackupPassword.strength(password).label))
                        .font(Type.meta)
                        .foregroundStyle(Theme.secondaryText)
                    Spacer()
                    MKButton(title: L10n.OTP.Backup.generatePassphrase, kind: .text) {
                        let phrase = OTPBackupPassword.generatePassphrase()
                        password = phrase
                        confirmation = phrase
                        errorText = nil
                    }
                }
            }
            if let errorText {
                Text(errorText)
                    .font(Type.meta)
                    .foregroundStyle(Theme.warningText)
            }

            HStack {
                Spacer()
                MKButton(title: L10n.Common.cancel, kind: .secondary, action: onCancel)
                MKButton(title: mode == .export ? L10n.OTP.Backup.exportButton
                         : L10n.OTP.Backup.restoreButton,
                         kind: .primary, isDefault: true, action: submit)
            }
        }
        .padding(Layout.Spacing.xl)
        .frame(width: 380)
    }

    private func submit() {
        if mode == .export {
            guard password == confirmation else {
                errorText = L10n.OTP.Backup.passwordMismatch
                return
            }
            if let error = OTPBackupPassword.validate(password) {
                errorText = error.errorDescription
                return
            }
        } else if let error = OTPBackupPassword.validateForOpen(password) {
            errorText = error.errorDescription
            return
        }
        errorText = nil
        onSubmit(password)
    }
}

private struct BackupPreviewSheet: View {
    let loaded: OTPBackupLoaded
    let onRestore: (Bool, Bool, [UUID: OTPBackupConflictChoice]) -> Void
    let onCancel: () -> Void

    @State private var restoreTrash: Bool
    @State private var applyDrift: Bool
    @State private var choices: [UUID: OTPBackupConflictChoice]

    init(loaded: OTPBackupLoaded,
         onRestore: @escaping (Bool, Bool, [UUID: OTPBackupConflictChoice]) -> Void,
         onCancel: @escaping () -> Void) {
        self.loaded = loaded
        self.onRestore = onRestore
        self.onCancel = onCancel
        _restoreTrash = State(initialValue: false)
        _applyDrift = State(initialValue: true)
        let conflicts = loaded.preview.active.conflicts + loaded.preview.trash.conflicts
        var initial: [UUID: OTPBackupConflictChoice] = [:]
        for conflict in conflicts { initial[conflict.id] = .keepLocal }
        _choices = State(initialValue: initial)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Layout.Spacing.m) {
            Text(L10n.OTP.Backup.previewTitle)
                .font(Type.panel)
            Text(L10n.OTP.Backup.previewNew(loaded.preview.active.newAccounts.count))
            Text(L10n.OTP.Backup.previewDuplicate(loaded.preview.active.duplicateLabels.count))
            Text(L10n.OTP.Backup.previewConflict(loaded.preview.active.conflicts.count))
            if !loaded.preview.trash.isEmpty {
                Toggle(isOn: $restoreTrash) {
                    Text(L10n.OTP.Backup.includeTrash(loaded.preview.trash.newAccounts.count
                                                     + loaded.preview.trash.conflicts.count))
                }
                .toggleStyle(.inkSwitch)
            }
            if loaded.preview.driftOffset != 0 {
                Toggle(isOn: $applyDrift) {
                    Text(L10n.OTP.Backup.restoreDrift(String(format: "%.0f", loaded.preview.driftOffset)))
                }
                .toggleStyle(.inkSwitch)
            }

            let conflicts = loaded.preview.active.conflicts
                + (restoreTrash ? loaded.preview.trash.conflicts : [])
            if !conflicts.isEmpty {
                Text(L10n.OTP.Backup.conflictTitle)
                    .font(Type.meta)
                    .foregroundStyle(Theme.secondaryText)
                ScrollView {
                    VStack(alignment: .leading, spacing: Layout.Spacing.s) {
                        ForEach(conflicts) { conflict in
                            HStack {
                                Text(conflict.label)
                                Spacer()
                                MKDropdown(items: [OTPBackupConflictChoice.keepLocal, .useBackup],
                                           title: { choice in
                                               choice == .keepLocal ? L10n.OTP.Backup.keepLocal
                                                   : L10n.OTP.Backup.useBackup
                                           },
                                           selection: binding(for: conflict.id),
                                           label: conflict.label)
                                    .frame(width: 150)
                            }
                        }
                    }
                }
                .frame(maxHeight: 180)
            }

            HStack {
                Spacer()
                MKButton(title: L10n.Common.cancel, kind: .secondary, action: onCancel)
                MKButton(title: L10n.OTP.Backup.restoreButton, kind: .primary, isDefault: true) {
                    onRestore(restoreTrash, applyDrift, choices)
                }
            }
        }
        .padding(Layout.Spacing.xl)
        .frame(width: 460)
    }

    private func binding(for id: UUID) -> Binding<OTPBackupConflictChoice> {
        Binding(get: { choices[id] ?? .keepLocal },
                set: { choices[id] = $0 })
    }
}
