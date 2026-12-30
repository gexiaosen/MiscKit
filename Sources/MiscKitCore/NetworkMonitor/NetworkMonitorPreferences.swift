import Foundation
import Observation

/// 流量监控自己的偏好（只属于这个功能，不进 AppSettings 全局设置）。
/// 菜单栏速率默认开（老板拍板）；「新程序联网通知」默认开，首次启动时按需申请系统通知权限。
///
/// 存储：本功能目录下的 `settings.json`（`FeatureStorage` / `FeatureSettings`）。
/// 老版本写在标准 `UserDefaults` 域里的 `networkMonitor.*` 键在首次加载时一次性迁入并删除。
@MainActor
@Observable
public final class NetworkMonitorPreferences {
    public static let shared = NetworkMonitorPreferences(
        settings: FeatureStorage
            .standard(for: .networkMonitor, legacyDirectoryName: "NetworkMonitor")
            .settings(legacyDefaults: .standard, legacyKeys: legacyDefaultsKeys))

    /// AppKit 侧（状态项控制器）靠它跟 SwiftUI 设置页的开关同步；SwiftUI 侧直接靠 @Observable。
    public static let changed = Notification.Name("app.misckit.networkMonitor.preferencesChanged")

    private static let menuBarKey = "networkMonitor.menuBarEnabled"
    private static let arrowsKey = "networkMonitor.showArrows"
    private static let notifyKey = "networkMonitor.notifyNewApp"

    /// 旧版标准 `UserDefaults` 域里的键：只用于一次性迁移（见 `FeatureSettings.migrateLegacy`）。
    public static let legacyDefaultsKeys = [menuBarKey, arrowsKey, notifyKey]

    @ObservationIgnored private let settings: FeatureSettings

    /// 菜单栏显示上下行速率
    public var menuBarEnabled: Bool {
        didSet {
            guard oldValue != menuBarEnabled else { return }
            settings.set(Self.menuBarKey, bool: menuBarEnabled)
            Self.postChanged()
        }
    }

    /// 速率带 ↑ ↓ 箭头；关掉只显示两条线
    public var showArrows: Bool {
        didSet {
            guard oldValue != showArrows else { return }
            settings.set(Self.arrowsKey, bool: showArrows)
            Self.postChanged()
        }
    }

    /// 新 App 第一次联网时发系统通知
    public var notifyNewApp: Bool {
        didSet {
            guard oldValue != notifyNewApp else { return }
            settings.set(Self.notifyKey, bool: notifyNewApp)
            Self.postChanged()
        }
    }

    public init(settings: FeatureSettings) {
        self.settings = settings
        menuBarEnabled = settings.bool(Self.menuBarKey, default: true)
        showArrows = settings.bool(Self.arrowsKey, default: true)
        notifyNewApp = settings.bool(Self.notifyKey, default: true)
    }

    private static func postChanged() {
        NotificationCenter.default.post(name: changed, object: nil)
    }
}