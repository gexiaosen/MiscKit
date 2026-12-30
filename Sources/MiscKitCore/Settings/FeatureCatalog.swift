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

/// 功能详情「功能说明」区的固定结构：两条功能要点 + 一条输入/结果示例。
public struct FeatureGuide: Equatable, Sendable {
    public struct Example: Equatable, Sendable {
        public let input: String
        public let result: String

        public init(input: String, result: String) {
            self.input = input
            self.result = result
        }
    }

    public let points: [String]
    public let example: Example

    public init(points: [String], example: Example) {
        self.points = points
        self.example = example
    }
}

/// 功能详情里「主要怎么用」的归类。只决定介绍文案与关键词区的呈现，不改变工具匹配逻辑。
public enum FeatureMatchMode: String, CaseIterable, Sendable {
    /// 直接输入名称/文本就匹配，关键词只作为可选的快捷入口词（应用、文件）。
    case autoPrimary
    /// 可直接输入识别，同时保留启动器关键词（稿纸、颜色、JSON 等）。
    case autoWithKeywords
    /// 主要靠启动器关键词触发（提醒、Hosts、词典）。
    case keywordsOnly
    /// 关键词绑定在每条内容上，不在功能级维护第二套词表（文本片段、快捷网址）。
    case itemBound
    /// 会议号/入会链接自动识别，关键词用于辅助识别号码（会议）。
    case anchor
}

/// 功能清单的分组、一句话说明、详情用法与匹配方式，集中放 Core 方便测试钉住「每个内建工具都有归属」。
/// 所有功能卡片都可进入自己的详情页；功能专属设置只放在该功能详情里。
@MainActor
public enum FeatureCatalog {
    public static let order: [FeatureGroup] = [.launch, .tools, .system, .safety]

    public static func group(for id: ToolID) -> FeatureGroup {
        switch id {
        case .apps, .files, .dictionary, .settings:
            return .launch
        case .calc, .color, .json, .memo, .snippet, .quicklink, .githubStars, .translate:
            return .tools
        case .meeting, .hosts, .system, .networkMonitor:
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
        case .translate: return L10n.tr("features.summary.translate")
        case .networkMonitor: return L10n.tr("features.summary.networkMonitor")
        default: return ""
        }
    }

    /// 功能详情头部下方的固定模板：两条功能要点 + 一条可运行示例。
    /// 所有内建功能都必须有值，具体由 `FeatureKeywordTests` 与本地化门禁钉住。
    public static func guide(for id: ToolID) -> FeatureGuide? {
        let points = L10n.Features.Guide.points(for: id)
        guard !points.isEmpty, let example = L10n.Features.Guide.example(for: id) else { return nil }
        return FeatureGuide(points: points,
                            example: FeatureGuide.Example(input: example.input, result: example.result))
    }

    /// 匹配方式决定详情里关键词区的标题与标记；条目绑定型不在功能级展示关键词卡片。
    public static func matchMode(for id: ToolID) -> FeatureMatchMode {
        switch id {
        case .apps, .files:
            return .autoPrimary
        case .calc, .color, .json, .memo, .otp, .settings, .system, .githubStars:
            return .autoWithKeywords
        case .reminder, .hosts, .dictionary, .networkMonitor:
            return .keywordsOnly
        case .snippet, .quicklink:
            return .itemBound
        case .meeting:
            return .anchor
        default:
            return .keywordsOnly
        }
    }
}