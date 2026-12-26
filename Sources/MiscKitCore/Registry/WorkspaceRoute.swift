import Foundation

/// 启动器内工作区的唯一 ID 映射。
/// 键盘、功能开关和 openTool 都读这里，不再各自维护一份 ToolID 清单。
public enum WorkspaceRoute: String, CaseIterable, Sendable {
    case file, hosts, reminder, otp, calc, color, json, memo, githubStars

    public init?(toolID: ToolID) {
        self.init(rawValue: toolID.rawValue)
    }

    public var toolID: ToolID { ToolID(rawValue) }
}
