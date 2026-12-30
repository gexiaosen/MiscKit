import AppKit
import IOKit.hid
import Observation
import UserNotifications

public enum PermissionState: String, Sendable {
    case granted
    case denied
    case notDetermined
    case unavailableOnThisOS

    public var label: String {
        switch self {
        case .granted: return L10n.Permissions.granted
        case .denied: return L10n.Permissions.denied
        case .notDetermined: return L10n.Permissions.notDetermined
        case .unavailableOnThisOS: return L10n.Permissions.unavailable
        }
    }

    public var isGranted: Bool { self == .granted }
}

/// 需要引导用户去系统设置里授予的权限面板。
/// 只列 MiscKit 真的用得到的：`inputMonitoring`（双击修饰键唤起读全局事件）、
/// `screenRecording`（只给「从屏幕选二维码」一次性截屏用）、`filesAndFolders`。
/// 「辅助功能」「相机」不在列——全仓库没有对应的 API 调用，不申请、也不展示。
public enum PermissionPane: String, Sendable {
    case inputMonitoring
    case screenRecording
    case notifications
    case filesAndFolders

    var settingsURL: String {
        switch self {
        case .inputMonitoring:
            return "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
        case .screenRecording:
            return "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        case .notifications:
            let bundleID = Bundle.main.bundleIdentifier ?? "app.misckit.MiscKit"
            return "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(bundleID)"
        case .filesAndFolders:
            return "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders"
        }
    }
}

/// 受限功能的权限真相来源。设置页与功能降级提示都读这里，
/// 避免各处自己判断权限。
@MainActor
@Observable
public final class PermissionCenter {
    public static let shared = PermissionCenter()

    public private(set) var inputMonitoring: PermissionState = .notDetermined
    /// 屏幕录制：没有公开 API 能区分「没问过」和「已拒绝」，所以首次保持 notDetermined，
    /// 用户点过授权且仍失败后才记为 denied；去系统设置打开后 refresh 会变回 granted。
    public private(set) var screenRecording: PermissionState = .notDetermined
    /// 系统通知权限（新程序首次联网通知等使用）。`getNotificationSettings` 异步读，
    /// refresh 后状态在主线程回填。
    public private(set) var notifications: PermissionState = .notDetermined

    private init() {}

    /// 只在值真的变了才写：视图和 `observeSummonChange` 都在观察这些属性，
    /// 定时重读若每次赋值会把"没变化"也当成一次变更，快捷键会被反复重注册。
    public func refresh() {
        let input: PermissionState
        switch IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) {
        case kIOHIDAccessTypeGranted: input = .granted
        case kIOHIDAccessTypeDenied: input = .denied
        default: input = .notDetermined
        }
        if inputMonitoring != input { inputMonitoring = input }

        let screen = CGPreflightScreenCaptureAccess()
        if screen {
            if screenRecording != .granted { screenRecording = .granted }
        } else if screenRecording == .granted {
            screenRecording = .denied
        }

        UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
            let state: PermissionState
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral:
                state = .granted
            case .denied:
                state = .denied
            case .notDetermined:
                state = .notDetermined
            @unknown default:
                state = .notDetermined
            }
            Task { @MainActor in
                guard let self else { return }
                if self.notifications != state { self.notifications = state }
            }
        }
    }

    /// 弹系统授权窗。注意：授予后进程需重启才能完全生效。
    public func promptInputMonitoring() {
        _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
        refresh()
    }

    /// 弹系统屏幕录制授权窗。只在用户主动点「从屏幕选二维码」时调用。
    public func promptScreenRecording() {
        if CGRequestScreenCaptureAccess() {
            screenRecording = .granted
        } else {
            screenRecording = .denied
        }
    }

    /// 弹系统通知授权窗。系统只在首次询问；拒绝后需要去系统设置里打开。
    public func promptNotifications() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { [weak self] granted, _ in
            Task { @MainActor in
                guard let self else { return }
                let state: PermissionState = granted ? .granted : .denied
                if self.notifications != state { self.notifications = state }
                self.refresh()
            }
        }
    }

    public func openSettings(_ pane: PermissionPane) {
        guard let url = URL(string: pane.settingsURL) else { return }
        NSWorkspace.shared.open(url)
    }
}