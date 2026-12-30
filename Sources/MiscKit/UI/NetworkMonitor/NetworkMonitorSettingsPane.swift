import MiscKitCore
import SwiftUI

/// 流量监控功能详情：菜单栏速率状态项、新程序联网通知、数据占用与清除、启动器关键词。
struct NetworkMonitorSettingsPane: View {
    @Environment(\.appLanguage) private var appLanguage
    @Bindable var prefs = NetworkMonitorPreferences.shared
    @State private var runtime = NetworkMonitorRuntime.shared
    @State private var showClearConfirm = false
    @State private var clearing = false
    @State private var databaseSize: Int64 = 0
    @State private var notice: String?
    @State private var noticeTone: ToastBanner.Tone = .success
    @State private var noticeTask: Task<Void, Never>?

    private var notifyBinding: Binding<Bool> {
        Binding(get: { prefs.notifyNewApp }, set: { value in
            prefs.notifyNewApp = value
            if value { runtime.refreshNotificationAuthorization() }
        })
    }

    var body: some View {
        let _ = appLanguage
        Form {
            if let error = runtime.startError {
                Section {
                    Label(L10n.NetworkMonitor.Settings.startFailed(error), systemImage: "exclamationmark.triangle")
                        .font(Type.label)
                        .foregroundStyle(Theme.errorText)
                }
            }
            if runtime.isRunning && !runtime.liveModel.available {
                Section {
                    Label(L10n.NetworkMonitor.Settings.unavailable, systemImage: "info.circle")
                        .font(Type.label)
                        .foregroundStyle(Theme.textBody)
                }
            }
            Section(L10n.NetworkMonitor.Settings.menuBarSection) {
                Toggle(L10n.NetworkMonitor.Settings.menuBarToggle, isOn: $prefs.menuBarEnabled)
                    .toggleStyle(.switch)
                Toggle(L10n.NetworkMonitor.Settings.arrowsToggle, isOn: $prefs.showArrows)
                    .toggleStyle(.switch)
                    .disabled(!prefs.menuBarEnabled)
            }
            Section(L10n.NetworkMonitor.Settings.notifySection) {
                Toggle(L10n.NetworkMonitor.Settings.notifyToggle, isOn: notifyBinding)
                    .toggleStyle(.switch)
                Text(L10n.NetworkMonitor.Settings.notifyHint)
                    .font(Type.meta)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section(L10n.NetworkMonitor.Settings.dataSection) {
                HStack {
                    Text(L10n.NetworkMonitor.Settings.databaseSize)
                        .font(Type.body)
                        .foregroundStyle(Theme.rowText)
                    Spacer(minLength: Layout.Spacing.s)
                    Text(TrafficFormat.bytes(Double(databaseSize)))
                        .font(Type.body)
                        .monospacedDigit()
                        .foregroundStyle(Theme.textBody)
                }
                Button(role: .destructive) {
                    showClearConfirm = true
                } label: {
                    Text(L10n.NetworkMonitor.Settings.clear)
                }
                .disabled(clearing)
                Text(L10n.NetworkMonitor.Settings.retainedHint)
                    .font(Type.meta)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section {
                FeatureKeywordEditor(toolID: .networkMonitor)
            } header: {
                FeatureKeywordSectionHeader(toolID: .networkMonitor)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .alert(L10n.NetworkMonitor.Settings.clearConfirmTitle, isPresented: $showClearConfirm) {
            Button(L10n.NetworkMonitor.Settings.clearConfirmAction, role: .destructive) {
                clearStats()
            }
            Button(L10n.Common.cancel, role: .cancel) {}
        } message: {
            Text(L10n.NetworkMonitor.Settings.clearConfirmMessage)
        }
        .overlay(alignment: .bottom) {
            if let notice {
                ToastBanner(text: notice, tone: noticeTone)
                    .padding(.bottom, Layout.Spacing.l)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                    .allowsHitTesting(false)
            }
        }
        .animation(.easeOut(duration: Layout.Motion.statusReveal), value: notice)
        .onAppear {
            databaseSize = runtime.databaseSize
        }
        .onDisappear {
            noticeTask?.cancel()
        }
    }

    private func clearStats() {
        guard !clearing else { return }
        clearing = true
        runtime.clearStats { failure in
            clearing = false
            databaseSize = runtime.databaseSize
            if let failure {
                showNotice(L10n.NetworkMonitor.Settings.clearFailed(failure), tone: .error)
            } else {
                showNotice(L10n.NetworkMonitor.Settings.cleared, tone: .success)
            }
        }
    }

    private func showNotice(_ text: String, tone: ToastBanner.Tone) {
        noticeTask?.cancel()
        noticeTone = tone
        notice = text
        noticeTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            notice = nil
        }
    }
}