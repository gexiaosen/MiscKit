import AppKit
import MiscKitCore

/// 画菜单栏那张两行速率的模板图。
/// 三列对齐：箭头靠左、数字靠右、单位靠左；宽度固定，数字跳动时不挤动旁边的图标。
@MainActor
final class NetworkRatesRenderer {
    private let font: NSFont
    private let showArrows: Bool
    private let arrowWidth: CGFloat
    private let numberWidth: CGFloat
    private let unitWidth: CGFloat
    private let gap1: CGFloat
    private let gap2: CGFloat = 2.5
    let width: CGFloat

    init(showArrows: Bool) {
        self.showArrows = showArrows
        font = Self.makeFont()
        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        func w(_ s: String) -> CGFloat { ceil((s as NSString).size(withAttributes: attrs).width) }
        arrowWidth = showArrows ? max(w("↑"), w("↓")) : 0
        gap1 = showArrows ? 2 : 0
        numberWidth = ["999", "99.9", "9.99"].map(w).max() ?? 20
        unitWidth = ["B/s", "KB/s", "MB/s", "GB/s", "TB/s", "PB/s"].map(w).max() ?? 24
        width = arrowWidth + gap1 + numberWidth + gap2 + unitWidth
    }

    /// monospacedDigitSystemFont 偶发返回 nil（声明是非空，Swift 不检查）；建一次缓存，拿到 nil 用系统字体顶。
    private static func makeFont() -> NSFont {
        let f = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .medium)
        if unsafeBitCast(f, to: UnsafeRawPointer?.self) == nil {
            return NSFont.systemFont(ofSize: 9.5, weight: .medium)
        }
        return f
    }

    /// 先把字画进位图：系统给菜单栏拍快照时只是贴图，不再重新排版文字。
    func image(up: Double, down: Double) -> NSImage {
        let height = NSStatusBar.system.thickness
        let scale = NSScreen.screens.map(\.backingScaleFactor).max() ?? 2
        let pw = Int((width * scale).rounded(.up)), ph = Int((height * scale).rounded(.up))
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pw, pixelsHigh: ph,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                         isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return NSImage() }
        rep.size = NSSize(width: width, height: height)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let lineH: CGFloat = 10.5
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
        let blockY = (height - lineH * 2) / 2 - 1
        func row(_ arrow: String, _ parts: (value: String, unit: String), y: CGFloat) {
            if showArrows {
                (arrow as NSString).draw(at: NSPoint(x: 0, y: y), withAttributes: attrs)
            }
            let n = parts.value as NSString
            let nWidth = n.size(withAttributes: attrs).width
            n.draw(at: NSPoint(x: arrowWidth + gap1 + numberWidth - nWidth, y: y), withAttributes: attrs)
            ((parts.unit + "/s") as NSString).draw(
                at: NSPoint(x: arrowWidth + gap1 + numberWidth + gap2, y: y),
                withAttributes: attrs)
        }
        row("↑", TrafficFormat.parts(up), y: blockY + lineH)
        row("↓", TrafficFormat.parts(down), y: blockY)
        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        image.isTemplate = true
        return image
    }
}
