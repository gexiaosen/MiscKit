import Foundation

/// OTP 接入内核契约（Phase 3 收尾）：认证数据从 `OTP/` 一次性迁入 `Features/otp/`
/// （旧目录保留兜底，Keychain service 不变，`settings.json` 记自动备份开关与 TOTP 漂移偏移），工作区路由 `otp`。
/// 自动快照的调度与回调由生命周期统一启停；关闭功能时停掉待写快照任务，不再后台碰磁盘。
@MainActor
public enum OTPFeature: MiscFeature {
    public static let id = ToolID.otp

    public static func makeRuntime() -> FeatureRuntime {
        let context = FeatureContext.standard(for: id, legacyDirectoryName: "OTP")
        let runtime = FeatureRuntime(context: context)
        runtime.workspace = FeatureWorkspaceDescriptor(route: .otp, toolID: id, openQuery: OTPTool.openQuery)
        runtime.lifecycle = OTPFeatureLifecycle()
        runtime.backgroundTasks = [
            FeatureBackgroundTask(name: "otp-backup-snapshot",
                                  cadence: "账户变更 2s 防抖；启动补一份；手动导出/恢复按需"),
        ]
        return runtime
    }
}

@MainActor
private final class OTPFeatureLifecycle: FeatureLifecycle {
    func setEnabled(_ enabled: Bool) {
        if enabled {
            OTPBackupManager.shared.start()
        } else {
            OTPBackupManager.shared.stop()
        }
    }

    func stop() {
        OTPBackupManager.shared.stop()
    }
}
