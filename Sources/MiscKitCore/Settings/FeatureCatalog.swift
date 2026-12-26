import Foundation

/// 设置「功能」页的分组。分组只影响展示，不影响工具注册顺序。
public enum FeatureGroup: String, CaseIterable, Identifiable, Sendable {
    case launch
    case tools
    case system
    case safety

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .launch: return L10n.Features.Group.launch
        case .tools: return L10n.Features.Group.tools
        case .system: return L10n.Features.Group.system
        case .safety: return L10n.Features.Group.safety
        }
    }
}

/// 功能清单的分组与一句话说明，集中放 Core 方便测试钉住「每个内建工具都有归属」。
@MainActor
public enum FeatureCatalog {
    public static let order: [FeatureGroup] = [.launch, .tools, .system, .safety]

    public static func group(for id: ToolID) -> FeatureGroup {
        switch id {
        case .apps, .files, .dictionary, .settings:
            return .launch
        case .calc, .color, .json, .memo, .snippet, .quicklink, .githubStars:
            return .tools
        case .meeting, .hosts, .system:
            return .system
        case .reminder, .otp:
            return .safety
        default:
            return .tools
        }
    }

    public static func summary(for id: ToolID) -> String {
        switch id {
        case .apps: return L10n.tr("features.summary.apps")
        case .files: return L10n.tr("features.summary.files")
        case .meeting: return L10n.tr("features.summary.meeting")
        case .otp: return L10n.tr("features.summary.otp")
        case .calc: return L10n.tr("features.summary.calc")
        case .color: return L10n.tr("features.summary.color")
        case .json: return L10n.tr("features.summary.json")
        case .memo: return L10n.tr("features.summary.memo")
        case .snippet: return L10n.tr("features.summary.snippet")
        case .reminder: return L10n.tr("features.summary.reminder")
        case .hosts: return L10n.tr("features.summary.hosts")
        case .system: return L10n.tr("features.summary.system")
        case .settings: return L10n.tr("features.summary.settings")
        case .quicklink: return L10n.tr("features.summary.quicklink")
        case .dictionary: return L10n.tr("features.summary.dictionary")
        case .githubStars: return L10n.tr("features.summary.githubStars")
        default: return ""
        }
    }
}