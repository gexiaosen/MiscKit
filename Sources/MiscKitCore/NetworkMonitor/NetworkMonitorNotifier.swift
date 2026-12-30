import Foundation
import UserNotifications

/// 「新 App 第一次联网」的系统通知。探针：只有功能开启且偏好打开时才向系统要授权。
@MainActor
public final class NetworkMonitorNotifier: NSObject, UNUserNotificationCenterDelegate {
    private var requested = false

    public override init() {
        super.init()
        UNUserNotificationCenter.current().delegate = self
    }

    public func prepareIfNeeded() {
        guard !requested else { return }
        requested = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, error in
            if let error {
                NetworkMonitorLog.info("通知授权失败：\(error.localizedDescription)")
            }
            NetworkMonitorLog.info("通知授权结果 granted=\(granted)")
        }
    }

    public func notify(_ id: TrafficAppIdentity) {
        guard id.kind == .app || id.kind == .cli else { return }
        let content = UNMutableNotificationContent()
        content.title = L10n.NetworkMonitor.Notify.title(id.displayName)
        content.body = id.path.isEmpty ? id.displayName : id.path
        let request = UNNotificationRequest(identifier: "network-monitor-new-app-" + id.key,
                                            content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            if let error {
                NetworkMonitorLog.info("通知发送失败：\(error.localizedDescription)")
            }
        }
    }

    public nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list])
    }
}