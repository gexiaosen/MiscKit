import Foundation

/// 启动器内工作区的唯一 ID 映射。
/// 键盘、功能开关和 openTool 都读这里，不再各自维护一份 ToolID 清单。
public enum WorkspaceRoute: String, CaseIterable, Sendable {
    case file, hosts, reminder, otp, calc, color, json, memo, githubStars, translate, networkMonitor

    /// `ToolID.files` 是复数，工作区路由是单数 `file`；这里做唯一映射，
    /// 不能靠 rawValue 直接相等，否则面板会把「搜索文件」当成外部动作收起。
    public init?(toolID: ToolID) {
        switch toolID {
        case .files:
            self = .file
        default:
            self.init(rawValue: toolID.rawValue)
        }
    }

    public var toolID: ToolID {
        switch self {
        case .file:
            return .files
        default:
            return ToolID(rawValue)
        }
    }
}
