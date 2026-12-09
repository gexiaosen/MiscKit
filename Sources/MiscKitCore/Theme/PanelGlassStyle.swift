import SwiftUI

/// 面板玻璃的语义档位。
///
/// 不直接用 SwiftUI 的 `Glass`：那个类型从 macOS 26 才有，而本 App 的最低系统是 14。
/// 视图层只拿这个枚举；26 以上由 `swiftUI` 映射回原生玻璃，14/15 回退成材质。
public enum PanelGlassStyle: Sendable {
    case regular
    case clear
}

public extension PanelGlassStyle {
    /// 映射到原生 Liquid Glass。只在 `if #available(macOS 26.0, *)` 分支里可用。
    @available(macOS 26.0, *)
    var swiftUI: Glass {
        switch self {
        case .regular: return .regular
        case .clear: return .clear
        }
    }
}
