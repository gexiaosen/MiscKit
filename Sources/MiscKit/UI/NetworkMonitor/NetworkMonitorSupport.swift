import AppKit
import MiscKitCore
import SwiftUI

extension Notification.Name {
    /// 从菜单栏速率状态项打开某个工作区；object 为 WorkspaceRoute 的 rawValue。
    static let misckitOpenWorkspace = Notification.Name("app.misckit.openWorkspace")
}

// MARK: - App 图标

/// 进程图标按身份缓存：App / CLI 读可执行文件所在包图标，聚合桶用 SF Symbol 兜底。
@MainActor
final class NetworkMonitorIconCache {
    static let shared = NetworkMonitorIconCache()
    /// 原来是无限增长的字典：流量页扫过的应用图标只进不出。改成跟其它图片缓存同一套治理——
    /// 张数与像素成本双上限，内存压力时整体清空、按需重建。
    private let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 128
        cache.totalCostLimit = 16 * 1024 * 1024
        CachePressureCenter.shared.register { cache.removeAllObjects() }
        return cache
    }()

    func image(for identity: TrafficAppIdentity) -> NSImage? {
        guard identity.kind == .app || identity.kind == .cli, !identity.path.isEmpty else { return nil }
        let key = identity.key as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let icon = NSWorkspace.shared.icon(forFile: identity.path)
        cache.setObject(icon, forKey: key, cost: imagePixelCost(icon))
        return icon
    }

    func symbol(for identity: TrafficAppIdentity) -> String {
        switch identity.kind {
        case .app: return "app.fill"
        case .cli: return "terminal.fill"
        case .system: return "gearshape.fill"
        case .other:
            return identity.key == TrafficAppIdentity.otherKey ? "ellipsis.circle.fill" : "clock.fill"
        }
    }
}

struct NetworkMonitorAppIcon: View {
    let identity: TrafficAppIdentity
    var size: CGFloat = 20

    var body: some View {
        if let icon = NetworkMonitorIconCache.shared.image(for: identity) {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
        } else {
            Image(systemName: NetworkMonitorIconCache.shared.symbol(for: identity))
                .font(Type.meta)
                .foregroundStyle(Theme.secondaryText)
                .frame(width: size, height: size)
        }
    }
}

// MARK: - 表面

private struct NetworkMonitorSurfaceModifier: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content
            .background(Theme.contentWell(for: scheme),
                        in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Theme.hairline, lineWidth: 0.5)
            }
    }
}

extension View {
    /// 流量监控内容卡：Glass 上的极淡底衬 + 一条 hairline，不叠加第二层材质。
    func networkMonitorSurface(cornerRadius: CGFloat = Layout.Metric.innerCornerRadius) -> some View {
        modifier(NetworkMonitorSurfaceModifier(cornerRadius: cornerRadius))
    }
}

// MARK: - 柱图

/// 下载在下、上传在上的堆叠柱，用于实时条 sparkline、按小时柱图与月报每日柱图。
struct NetworkMonitorBars: View {
    let values: [TrafficBytes]
    var spacing: CGFloat = 2
    var cornerRadius: CGFloat = 1.5
    var highlighted: Int?

    var body: some View {
        GeometryReader { geo in
            let peak = max(values.map { Double($0.total) }.max() ?? 0, 1)
            HStack(alignment: .bottom, spacing: spacing) {
                ForEach(values.indices, id: \.self) { index in
                    let bytes = values[index]
                    let total = Double(bytes.total)
                    let height = total > 0 ? max(2, geo.size.height * total / peak) : 0.5
                    let uploadShare = total > 0 ? Double(bytes.tx) / total : 0
                    VStack(spacing: 0) {
                        Spacer(minLength: 0)
                        VStack(spacing: 0) {
                            Rectangle()
                                .fill(bytes.tx > 0 ? Theme.trafficUpload : Color.clear)
                                .frame(height: height * uploadShare)
                            Rectangle()
                                .fill(bytes.rx > 0 ? Theme.trafficDownload : Color.clear)
                                .frame(height: height * (1 - uploadShare))
                        }
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                        .opacity(bytes.total > 0 ? 1 : 0.3)
                    }
                    .frame(maxWidth: .infinity)
                    .opacity(highlighted == nil || highlighted == index ? 1 : 0.3)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - 数据小卡

struct NetworkMonitorStatTile: View {
    let title: String
    let value: String
    var color: Color = Theme.rowText

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(Type.meta)
                .foregroundStyle(Theme.textBody)
            Text(value)
                .font(Type.row.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .networkMonitorSurface(cornerRadius: Layout.Metric.tileCornerRadius)
    }
}

// MARK: - 文案与日期辅助

@MainActor
enum NetworkMonitorText {
    private static var formatters: [String: DateFormatter] = [:]

    static var locale: Locale {
        Locale(identifier: L10n.effectiveLanguage == .en ? "en_US" : "zh_CN")
    }

    /// 曲线坐标轴、时间条这类高频路径会反复要时间文本；DateFormatter 建一个缓存着用，不每次新建。
    private static func formatter(_ format: String) -> DateFormatter {
        let lang = L10n.effectiveLanguage == .en ? "en" : "zh"
        let key = "\(lang)|\(format)"
        if let cached = formatters[key] { return cached }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.dateFormat = format
        formatters[key] = formatter
        return formatter
    }

    static func clock(_ date: Date) -> String {
        formatter("HH:mm").string(from: date)
    }

    static func monthTitle(_ date: Date) -> String {
        formatter(L10n.effectiveLanguage == .en ? "MMMM yyyy" : "yyyy年M月").string(from: date)
    }

    static func sum(_ rows: [(TrafficAppIdentity, TrafficBytes)]) -> TrafficBytes {
        var total = TrafficBytes()
        for (_, bytes) in rows { total += bytes }
        return total
    }

    static func sum(_ rows: [TrafficAppTotal]) -> TrafficBytes {
        var total = TrafficBytes()
        for row in rows { total += row.bytes }
        return total
    }
}