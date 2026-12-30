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
/// 传入 `titles` 后启用悬浮提示：高亮当前柱、其余柱变淡，并在柱上方浮出下载/上传数值卡。
struct NetworkMonitorBars: View {
    let values: [TrafficBytes]
    var spacing: CGFloat = 2
    var cornerRadius: CGFloat = 1.5
    var highlighted: Int?
    /// 每根柱子的时段 / 日期标题；nil 表示不需要悬浮提示（实时条 sparkline）。
    var titles: [String]?

    @State private var hoverIndex: Int?

    private static let tooltipWidth: CGFloat = 150

    var body: some View {
        GeometryReader { geo in
            let active = hoverIndex ?? highlighted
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
                    .opacity(active == nil || active == index ? 1 : 0.3)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .bottom)
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                guard titles != nil, !values.isEmpty, geo.size.width > 0 else { return }
                switch phase {
                case .active(let location):
                    let slot = geo.size.width / CGFloat(values.count)
                    let index = min(max(Int(location.x / max(slot, 1)), 0), values.count - 1)
                    if hoverIndex != index { hoverIndex = index }
                case .ended:
                    if hoverIndex != nil { hoverIndex = nil }
                }
            }
            .overlay(alignment: .topLeading) {
                if let index = hoverIndex,
                   let titles, titles.indices.contains(index), values.indices.contains(index) {
                    let slot = geo.size.width / CGFloat(values.count)
                    let barCenter = (CGFloat(index) + 0.5) * slot
                    let maxX = max(geo.size.width - Self.tooltipWidth, 0)
                    NetworkMonitorBarTooltip(title: titles[index], bytes: values[index])
                        .frame(width: Self.tooltipWidth, alignment: .leading)
                        .offset(x: min(max(barCenter - Self.tooltipWidth / 2, 0), maxX),
                                y: -52)
                        .allowsHitTesting(false)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// 柱图悬浮卡：标题 + 蓝色下载 / 橙色上传，颜色与柱体一一对应。
private struct NetworkMonitorBarTooltip: View {
    let title: String
    let bytes: TrafficBytes

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(Type.micro)
                .foregroundStyle(Theme.textBody)
                .lineLimit(1)
            legendRow(color: Theme.trafficDownload,
                      text: "\(L10n.NetworkMonitor.Rank.download) \(TrafficFormat.bytes(Double(bytes.rx)))")
            legendRow(color: Theme.trafficUpload,
                      text: "\(L10n.NetworkMonitor.Rank.upload) \(TrafficFormat.bytes(Double(bytes.tx)))")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Theme.inkInverted,
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 0.5)
        }
        .shadow(color: Theme.chromeShadow, radius: 6, y: 2)
    }

    private func legendRow(color: Color, text: String) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(text)
                .font(Type.micro)
                .monospacedDigit()
                .foregroundStyle(Theme.rowText)
                .lineLimit(1)
        }
    }
}

// MARK: - 日期选择

/// 排行页日期选择：24pt 胶囊按钮（日历图标 + 日期 + chevron），点开自绘月历浮层。
/// 与 ChipSegment 同高同胶囊底，不用系统 compact DatePicker 的蓝框与上下箭头。
struct NetworkMonitorDatePicker: View {
    let date: Date
    let isOn: Bool
    let onPick: (Date) -> Void

    @State private var showPopover = false
    @State private var monthAnchor: Date = Date()
    @State private var hovering = false
    @State private var settings = AppSettings.shared
    @State private var a11y = AccessibilityPreferences.shared

    var body: some View {
        Button {
            monthAnchor = NetworkMonitorCalendarPopover.monthStart(date)
            showPopover.toggle()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "calendar")
                    .font(Type.meta)
                Text(NetworkMonitorText.dayTitle(date))
                    .font(Type.label.weight(isOn ? .semibold : .regular))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(Type.micro.weight(.semibold))
                    .opacity(0.65)
            }
            .foregroundStyle(isOn ? Theme.inkInverted : Theme.textBody)
            .padding(.horizontal, 9)
            .frame(height: 24)
            .background {
                Capsule().fill(isOn ? Theme.ink
                               : (hovering ? Theme.controlHoverFill : Theme.chipFill))
            }
            .overlay {
                if !isOn {
                    Capsule().strokeBorder(Theme.hairline, lineWidth: 0.5)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(feedback, value: hovering)
        .animation(feedback, value: isOn)
        .popover(isPresented: $showPopover, arrowEdge: .bottom) {
            NetworkMonitorCalendarPopover(
                anchor: $monthAnchor,
                selectedDate: date,
                onPick: { picked in
                    onPick(picked)
                    showPopover = false
                }
            )
            .presentationBackground(Theme.inkInverted)
            .presentationCornerRadius(14)
        }
        .accessibilityLabel("\(L10n.NetworkMonitor.Rank.dateLabel) \(NetworkMonitorText.dayTitle(date))")
    }

    private var feedback: Animation? {
        let duration = a11y.motionDuration(Layout.Motion.hoverFeedback, scale: settings.motionScale)
        return duration > 0 ? .easeOut(duration: duration) : nil
    }
}

/// 自绘月历：周一/周日起始跟随系统日历，6×7 固定格数，选中墨色圆底、今天小点、悬浮浅底、未来日期禁用。
struct NetworkMonitorCalendarPopover: View {
    @Binding var anchor: Date
    let selectedDate: Date
    let onPick: (Date) -> Void

    private static let cellSize: CGFloat = 28
    private static let cellHeight: CGFloat = 26
    private static let gridWidth: CGFloat = cellSize * 7

    var body: some View {
        VStack(spacing: 6) {
            header
            weekdayHeader
            dayGrid
        }
        .padding(10)
        .frame(width: Self.gridWidth + 20)
    }

    static func monthStart(_ date: Date) -> Date {
        let calendar = Calendar.current
        return calendar.date(from: calendar.dateComponents([.year, .month], from: date)) ?? date
    }

    private var calendar: Calendar {
        var calendar = Calendar.current
        calendar.locale = NetworkMonitorText.locale
        return calendar
    }

    private var today: Date {
        calendar.startOfDay(for: Date())
    }

    private var selectedDay: Date {
        calendar.startOfDay(for: selectedDate)
    }

    private var currentMonthStart: Date {
        Self.monthStart(today)
    }

    private var monthStart: Date {
        Self.monthStart(anchor)
    }

    private var canGoNext: Bool {
        monthStart < currentMonthStart
    }

    private var weekdayHeaders: [String] {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        guard !symbols.isEmpty else { return [] }
        let first = min(max(calendar.firstWeekday - 1, 0), symbols.count - 1)
        return Array(symbols[first...]) + Array(symbols[..<first])
    }

    private var dayCells: [Date?] {
        let cal = calendar
        let start = monthStart
        guard let range = cal.range(of: .day, in: .month, for: start),
              let weekday = cal.dateComponents([.weekday], from: start).weekday else { return [] }
        let leading = (weekday - cal.firstWeekday + 7) % 7
        var cells: [Date?] = Array(repeating: nil, count: leading)
        for offset in 0..<range.count {
            if let day = cal.date(byAdding: .day, value: offset, to: start) {
                cells.append(cal.startOfDay(for: day))
            }
        }
        while cells.count % 7 != 0 { cells.append(nil) }
        return cells
    }

    private var header: some View {
        HStack(spacing: 2) {
            NetworkMonitorCalendarNavButton(systemName: "chevron.left",
                                            label: L10n.NetworkMonitor.Month.previousMonth) {
                shiftMonth(-1)
            }
            Text(NetworkMonitorText.monthTitle(monthStart))
                .font(Type.body.weight(.semibold))
                .foregroundStyle(Theme.rowText)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
                .layoutPriority(1)
            NetworkMonitorCalendarNavButton(systemName: "chevron.right",
                                            label: L10n.NetworkMonitor.Month.nextMonth,
                                            enabled: canGoNext) {
                shiftMonth(1)
            }
            PanelTextButton(title: L10n.NetworkMonitor.Period.today) {
                onPick(Date())
            }
        }
        .frame(height: 24)
    }

    private var weekdayHeader: some View {
        HStack(spacing: 0) {
            ForEach(Array(weekdayHeaders.enumerated()), id: \.offset) { _, symbol in
                Text(symbol)
                    .font(Type.micro)
                    .foregroundStyle(Theme.textBody)
                    .frame(width: Self.cellSize, height: 14)
            }
        }
    }

    private var dayGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(Self.cellSize), spacing: 0), count: 7),
                  spacing: 2) {
            ForEach(Array(dayCells.enumerated()), id: \.offset) { _, day in
                if let day {
                    NetworkMonitorCalendarDayCell(
                        title: "\(calendar.component(.day, from: day))",
                        accessibilityTitle: NetworkMonitorText.dayTitle(day),
                        isSelected: day == selectedDay,
                        isToday: day == today,
                        isFuture: day > today
                    ) {
                        onPick(day)
                    }
                } else {
                    Color.clear
                        .frame(width: Self.cellSize, height: Self.cellHeight)
                }
            }
        }
        .frame(width: Self.gridWidth)
    }

    private func shiftMonth(_ delta: Int) {
        guard let next = calendar.date(byAdding: .month, value: delta, to: monthStart) else { return }
        if delta > 0, next > currentMonthStart { return }
        anchor = next
    }
}

private struct NetworkMonitorCalendarNavButton: View {
    let systemName: String
    let label: String
    var enabled: Bool = true
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(Type.meta.weight(.semibold))
                .foregroundStyle(enabled ? Theme.textBody : Theme.decorationOnly)
                .frame(width: 24, height: 24)
                .background {
                    Circle().fill(hovering && enabled ? Theme.controlHoverFill : Color.clear)
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { hovering = $0 }
        .accessibilityLabel(label)
    }
}

private struct NetworkMonitorCalendarDayCell: View {
    let title: String
    let accessibilityTitle: String
    let isSelected: Bool
    let isToday: Bool
    let isFuture: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 0) {
                Text(title)
                    .font(Type.label.weight(isSelected ? .semibold : .regular))
                    .monospacedDigit()
                    .foregroundStyle(foreground)
                Circle()
                    .fill(isToday && !isSelected ? Theme.trafficDownload : Color.clear)
                    .frame(width: 3, height: 3)
            }
            .frame(width: 28, height: 26)
            .background {
                Circle()
                    .fill(isSelected ? Theme.ink
                          : (hovering && !isFuture ? Theme.controlHoverFill : Color.clear))
                    .frame(width: 26, height: 26)
            }
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(isFuture)
        .onHover { hovering = $0 }
        .accessibilityLabel(accessibilityTitle)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var foreground: Color {
        if isSelected { return Theme.inkInverted }
        if isFuture { return Theme.decorationOnly }
        return Theme.rowText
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

    /// 选中桶的时间范围：不足 1 分钟的桶只显示开始分钟，不出现秒。
    static func rangeTitle(start: Int, seconds: Int) -> String {
        let from = Date(timeIntervalSince1970: TimeInterval(start))
        if seconds < 60 {
            return clock(from)
        }
        let to = Date(timeIntervalSince1970: TimeInterval(start + seconds))
        return "\(clock(from))–\(clock(to))"
    }

    /// 按小时柱图的悬浮标题：`15:00–16:00`。
    static func hourRange(_ hour: Int) -> String {
        String(format: "%02d:00–%02d:00", hour, hour + 1)
    }

    static func monthTitle(_ date: Date) -> String {
        formatter(L10n.effectiveLanguage == .en ? "MMMM yyyy" : "yyyy年M月").string(from: date)
    }

    static func dayTitle(_ date: Date) -> String {
        let calendar = Calendar.current
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: Date())
        let format: String
        if L10n.effectiveLanguage == .en {
            format = sameYear ? "MMM d" : "MMM d, yyyy"
        } else {
            format = sameYear ? "M月d日" : "yyyy年M月d日"
        }
        return formatter(format).string(from: date)
    }

    static func dayTitle(key: String) -> String {
        guard let date = TrafficDay.date(key) else { return key }
        return dayTitle(date)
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