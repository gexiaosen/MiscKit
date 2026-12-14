import Foundation
import LocalAuthentication

/// 导出/恢复前的本机确认。日常复制验证码不走这里：
/// 每一次出码都弹生物识别会把“快捷键随手用”的体验彻底毁掉。
///
/// 用 `.deviceOwnerAuthentication`（Touch ID 或登录密码）而不是只认生物识别：
/// 没有 Touch ID 的 Mac 也应该能导出/恢复；设备密码同样是本机用户在场的证明。
@MainActor
public enum OTPBackupBiometrics {
    public static var isAvailable: Bool {
        var error: NSError?
        return LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: &error)
    }

    public static func authenticate(reason: String) async -> Bool {
        let context = LAContext()
        context.localizedCancelTitle = L10n.Common.cancel
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            return false
        }
        return await withCheckedContinuation { continuation in
            context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, _ in
                continuation.resume(returning: success)
            }
        }
    }
}
