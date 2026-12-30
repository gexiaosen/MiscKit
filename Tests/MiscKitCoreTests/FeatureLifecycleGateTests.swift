import Foundation
import Testing

@testable import MiscKitCore

/// App 侧生命周期接线门禁：提醒中枢与 OTP 备份的启停必须走 `FeatureRegistry` 生命周期，
/// 不能再在 `AppDelegate` 里手动 start / 挂回调绕过功能开关。
@Suite("功能生命周期接线门禁")
struct FeatureLifecycleGateTests {
    private func source(_ relative: String) throws -> String {
        let root = #filePath.components(separatedBy: "/Tests/").first!
        return try String(contentsOfFile: "\(root)/Sources/\(relative)", encoding: .utf8)
    }

    @Test("提醒中枢与 OTP 备份由注册表生命周期驱动，AppDelegate 不再直连")
    func appLifecyclesGoThroughRegistry() throws {
        let hosts = try source("MiscKit/App/Features/FeatureHosts.swift")
        #expect(hosts.contains("runtime(for: .reminder)?.lifecycle = ReminderCenterLifecycle(center: reminders)"))
        #expect(hosts.contains("func setEnabled(_ enabled: Bool)") && hosts.contains("center.start()") && hosts.contains("center.stop()"))

        let delegate = try source("MiscKit/App/AppDelegate.swift")
        #expect(delegate.contains("hosts.attachLifecycles(reminders: reminders)"))
        #expect(!delegate.contains("reminders.start()"))
        #expect(!delegate.contains("OTPStore.shared.onBackupNeeded"))
        #expect(!delegate.contains("OTPBackupManager"))

        let reminder = try source("MiscKit/App/ReminderCenter.swift")
        #expect(!reminder.contains("observeFeatureSwitch"))
        #expect(reminder.contains("guard timer == nil else { return }"))
        #expect(reminder.contains("NSWorkspace.shared.notificationCenter.removeObserver(token)"))
    }
}