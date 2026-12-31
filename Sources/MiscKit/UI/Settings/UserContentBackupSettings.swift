import AppKit
import MiscKitCore
import SwiftUI
import UniformTypeIdentifiers

/// 通用设置里的普通内容备份。OTP 仍使用独立加密流程，这里不接触任何密钥。
struct UserContentBackupSettingsContent: View {
    @State private var manager = UserContentBackupManager()
    @State private var isWorking = false
    @State private var statusMessage: String?
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Layout.Spacing.s) {
            Text(L10n.Settings.UserContent.detail)
                .font(Type.meta)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Layout.Spacing.s) {
                MKButton(title: L10n.Settings.UserContent.export, kind: .secondary) { chooseExport() }
                    .disabled(isWorking)
                MKButton(title: L10n.Settings.UserContent.restore, kind: .secondary) { chooseRestore() }
                    .disabled(isWorking)
                if isWorking { ProgressView().controlSize(.small) }
            }
            if let statusMessage {
                Text(statusMessage)
                    .font(Type.meta)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, Layout.Spacing.xs)
        .alert(L10n.Settings.UserContent.errorTitle, isPresented: errorBinding) {
            Button(L10n.Common.ok) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }

    private func chooseExport() {
        let panel = NSSavePanel()
        panel.title = L10n.Settings.UserContent.chooseExport
        panel.nameFieldStringValue = UserContentBackupManager.exportFileName()
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }

        isWorking = true
        defer { isWorking = false }
        do {
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            let data = try manager.exportData(appVersion: version)
            try data.write(to: url, options: .atomic)
            statusMessage = L10n.Settings.UserContent.exported
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func chooseRestore() {
        let panel = NSOpenPanel()
        panel.title = L10n.Settings.UserContent.chooseRestore
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }

        isWorking = true
        defer { isWorking = false }
        let backup: UserContentBackup
        let preview: UserContentRestorePreview
        do {
            backup = try manager.load(from: url)
            preview = manager.preview(backup)
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        guard preview.total > 0 else {
            statusMessage = L10n.Settings.UserContent.noChanges
            return
        }

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = L10n.Settings.UserContent.confirmTitle
        alert.informativeText = L10n.Settings.UserContent.confirm(preview)
        alert.addButton(withTitle: L10n.Settings.UserContent.confirmRestore)
        alert.addButton(withTitle: L10n.Common.cancel)
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        do {
            let report = try manager.restore(backup)
            statusMessage = report.totalAdded == 0
                ? L10n.Settings.UserContent.noChanges
                : L10n.Settings.UserContent.restored(report)
        } catch {
            errorMessage = L10n.Settings.UserContent.restoreFailed(error.localizedDescription)
        }
    }
}
