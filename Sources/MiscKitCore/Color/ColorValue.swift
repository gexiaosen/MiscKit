import Foundation
import SwiftUI

/// 颜色值：界面里所有彩色像素的唯一数据形态。
///
/// 色板数据（传统色、渐变）与输入框里的 `#3A7BD5`、`rgb(58, 123, 213)`、`hsl(210, 60%, 40%)`
/// 都先解成它，视图只拿 `.swiftUIColor` 去画 —— 所以视图层仍然不出现任何色值字面量，
/// 和 `Theme` 那条"颜色只有一个来源"的规矩不冲突：这里的来源是**数据**，不是设计令牌。
public struct ColorValue: Hashable, Sendable {
    /// 0...1，sRGB
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = min(max(red, 0), 1)
        self.green = min(max(green, 0), 1)
        self.blue = min(max(blue, 0), 1)
        self.alpha = min(max(alpha, 0), 1)
    }

    /// 0...255 的整数输入（取色、剪贴板里常见的那种写法）
    public init(r8: Int, g8: Int, b8: Int, alpha: Double = 1) {
        self.init(red: Double(r8) / 255, green: Double(g8) / 255, blue: Double(b8) / 255, alpha: alpha)
    }

    public static let white = ColorValue(red: 1, green: 1, blue: 1)
    public static let black = ColorValue(red: 0, green: 0, blue: 0)
    /// 打开色彩页但还没输入、也没点过任何一格时显示的那一格。
    /// 取 macOS 控件蓝的 sRGB：它是面板里唯一一个"用户已经认识"的颜色，不引进新色。
    public static let systemBlue = ColorValue(red: 0.0, green: 0.478, blue: 1.0)

    // MARK: - 解析

    /// `#RGB` / `#RRGGBB` / `#RRGGBBAA` / `RRGGBB` / `rgb()` / `rgba()` / `hsl()` / `hsla()`。
    /// 认不出就是 nil —— 调用方据此判断"这段文字不是颜色"，别退回黑。
    public init?(text raw: String) {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while text.hasSuffix(";") || text.hasSuffix(",") { text.removeLast() }
        guard !text.isEmpty else { return nil }

        if text.hasPrefix("rgb") {
            guard let body = Self.parenthesized(text), let parsed = Self.parseRGB(body) else { return nil }
            self = parsed
            return
        }
        if text.hasPrefix("hsl") {
            guard let body = Self.parenthesized(text), let parsed = Self.parseHSL(body) else { return nil }
            self = parsed
            return
        }
        if let parsed = Self.parseHex(text) {
            self = parsed
            return
        }
        return nil
    }

    public init?(hex raw: String) {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if text.hasPrefix("#") { text.removeFirst() }
        guard let parsed = Self.parseHex(text) else { return nil }
        self = parsed
    }

    /// 一段文字里"像颜色"的最长前缀，给启动器边打边认用。
    public static func matchPrefix(in text: String) -> ColorValue? {
        guard let parsed = ColorValue(text: text) else { return nil }
        return parsed
    }

    private static func parseHex(_ text: String) -> ColorValue? {
        let hadHash = text.hasPrefix("#")
        let hex = hadHash ? String(text.dropFirst()) : text
        guard hex.allSatisfy(\.isHexDigit) else { return nil }
        // 三/四位短写必须带 `#`：裸写 `abc` 是词，不是颜色，认了它会和启动器里的应用名抢位置。
        guard hadHash || (hex.count != 3 && hex.count != 4) else { return nil }
        func byte(_ pair: Substring) -> Double { Double(UInt8(pair, radix: 16) ?? 0) / 255 }
        switch hex.count {
        case 3, 4:
            let digits = Array(hex)
            let expanded = digits.map { "\($0)\($0)" }.joined()
            return parseHex("#" + expanded)
        case 6:
            let d = Array(hex)
            return ColorValue(red: byte(Substring(String(d[0...1]))),
                              green: byte(Substring(String(d[2...3]))),
                              blue: byte(Substring(String(d[4...5]))))
        case 8:
            let d = Array(hex)
            return ColorValue(red: byte(Substring(String(d[0...1]))),
                              green: byte(Substring(String(d[2...3]))),
                              blue: byte(Substring(String(d[4...5]))),
                              alpha: byte(Substring(String(d[6...7]))))
        default:
            return nil
        }
    }

    private static func parenthesized(_ text: String) -> Substring? {
        guard let open = text.firstIndex(of: "("), text.hasSuffix(")") else { return nil }
        return text[text.index(after: open)..<text.index(before: text.endIndex)]
    }

    private static func parts(_ body: Substring) -> [String] {
        body.split(whereSeparator: { ",/ ".contains($0) }).map(String.init)
    }

    private static func parseRGB(_ body: Substring) -> ColorValue? {
        let items = parts(body)
        guard items.count >= 3 else { return nil }
        func channel(_ raw: String) -> Double? {
            if raw.hasSuffix("%") {
                guard let pct = Double(raw.dropLast()) else { return nil }
                return pct / 100
            }
            guard let v = Double(raw) else { return nil }
            return v / 255
        }
        guard let r = channel(items[0]), let g = channel(items[1]), let b = channel(items[2]) else {
            return nil
        }
        var a = 1.0
        if items.count >= 4 {
            if items[3].hasSuffix("%") {
                a = (Double(items[3].dropLast()) ?? 100) / 100
            } else {
                a = Double(items[3]) ?? 1
            }
        }
        return ColorValue(red: r, green: g, blue: b, alpha: a)
    }

    private static func parseHSL(_ body: Substring) -> ColorValue? {
        let items = parts(body)
        guard items.count >= 3 else { return nil }
        let hueText = items[0].replacingOccurrences(of: "deg", with: "")
        guard let h = Double(hueText),
              let s = Double(items[1].replacingOccurrences(of: "%", with: "")),
              let l = Double(items[2].replacingOccurrences(of: "%", with: "")) else { return nil }
        var a = 1.0
        if items.count >= 4 {
            if items[3].hasSuffix("%") {
                a = (Double(items[3].dropLast()) ?? 100) / 100
            } else {
                a = Double(items[3]) ?? 1
            }
        }
        return ColorValue(hue: h, saturation: s / 100, lightness: l / 100, alpha: a)
    }

    public init(hue: Double, saturation: Double, lightness: Double, alpha: Double = 1) {
        let h = (hue.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 360
        let s = min(max(saturation, 0), 1)
        let l = min(max(lightness, 0), 1)
        if s == 0 {
            self.init(red: l, green: l, blue: l, alpha: alpha)
            return
        }
        let q = l < 0.5 ? l * (1 + s) : l + s - l * s
        let p = 2 * l - q
        func channel(_ t: Double) -> Double {
            var t = t
            if t < 0 { t += 1 }
            if t > 1 { t -= 1 }
            if t < 1.0 / 6 { return p + (q - p) * 6 * t }
            if t < 0.5 { return q }
            if t < 2.0 / 3 { return p + (q - p) * (2.0 / 3 - t) * 6 }
            return p
        }
        self.init(red: channel(h + 1.0 / 3), green: channel(h), blue: channel(h - 1.0 / 3), alpha: alpha)
    }

    // MARK: - 输出

    public var hexString: String {
        String(format: "#%02X%02X%02X",
               Int((red * 255).rounded()), Int((green * 255).rounded()), Int((blue * 255).rounded()))
    }

    /// 带透明度时给 8 位，否则给 6 位 —— 复制出去就能直接用。
    public var hexStringWithAlpha: String {
        guard alpha < 0.999 else { return hexString }
        return hexString + String(format: "%02X", Int((alpha * 255).rounded()))
    }

    public var rgbString: String {
        "rgb(\(Int((red * 255).rounded())), \(Int((green * 255).rounded())), \(Int((blue * 255).rounded())))"
    }

    public var hslParts: (hue: Double, saturation: Double, lightness: Double) {
        let maxV = max(red, green, blue), minV = min(red, green, blue)
        let l = (maxV + minV) / 2
        guard maxV != minV else { return (0, 0, l) }
        let d = maxV - minV
        let s = l > 0.5 ? d / (2 - maxV - minV) : d / (maxV + minV)
        var h: Double
        switch maxV {
        case red: h = (green - blue) / d + (green < blue ? 6 : 0)
        case green: h = (blue - red) / d + 2
        default: h = (red - green) / d + 4
        }
        h *= 60
        return (h, s, l)
    }

    public var hslString: String {
        let (h, s, l) = hslParts
        return "hsl(\(Int(h.rounded())), \(Int((s * 100).rounded()))%, \(Int((l * 100).rounded()))%)"
    }

    public var hsvParts: (hue: Double, saturation: Double, value: Double) {
        let maxV = max(red, green, blue), minV = min(red, green, blue)
        let d = maxV - minV
        let v = maxV
        let s = maxV == 0 ? 0 : d / maxV
        var h = 0.0
        if d != 0 {
            switch maxV {
            case red: h = (green - blue) / d + (green < blue ? 6 : 0)
            case green: h = (blue - red) / d + 2
            default: h = (red - green) / d + 4
            }
            h *= 60
        }
        return (h, s, v)
    }

    public var hsvString: String {
        let (h, s, v) = hsvParts
        return "hsv(\(Int(h.rounded())), \(Int((s * 100).rounded()))%, \(Int((v * 100).rounded()))%)"
    }

    public var cmykString: String {
        let k = 1 - max(red, green, blue)
        guard k < 1 else { return "cmyk(0%, 0%, 0%, 100%)" }
        let c = (1 - red - k) / (1 - k)
        let m = (1 - green - k) / (1 - k)
        let y = (1 - blue - k) / (1 - k)
        return String(format: "cmyk(%.0f%%, %.0f%%, %.0f%%, %.0f%%)",
                      c * 100, m * 100, y * 100, k * 100)
    }

    /// CIE Lab（D65）。设计工具互换色板时最常要的一档。
    public var labString: String {
        func linear(_ c: Double) -> Double {
            c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        let r = linear(red), g = linear(green), b = linear(blue)
        let x = (r * 0.4124 + g * 0.3576 + b * 0.1805) / 0.95047
        let y = (r * 0.2126 + g * 0.7152 + b * 0.0722) / 1.00000
        let z = (r * 0.0193 + g * 0.1192 + b * 0.9505) / 1.08883
        func f(_ t: Double) -> Double {
            t > 0.008856 ? pow(t, 1.0 / 3) : (7.787 * t + 16.0 / 116)
        }
        let fx = f(x), fy = f(y), fz = f(z)
        return String(format: "lab(%.0f, %.0f, %.0f)",
                      116 * fy - 16, 500 * (fx - fy), 200 * (fy - fz))
    }

    // MARK: - 明暗

    /// WCAG 相对亮度。对比度与"这块色上该放白字还是黑字"都从这里出。
    public var relativeLuminance: Double {
        func linear(_ c: Double) -> Double {
            c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    public func contrast(with other: ColorValue) -> Double {
        let a = relativeLuminance, b = other.relativeLuminance
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// 这块色上压白字更清楚，还是黑字更清楚。与外观无关 —— 判断对象是色块本身。
    public var readsBetterWithDarkText: Bool {
        contrast(with: .black) >= contrast(with: .white)
    }

    // MARK: - 衍生

    /// 转色相（保饱和度与明度）。互补 / 三分 / 类似色都从这一条出来。
    public func rotated(by degrees: Double) -> ColorValue {
        let (h, s, l) = hslParts
        return ColorValue(hue: h + degrees, saturation: s, lightness: l, alpha: alpha)
    }

    public func withAlpha(_ value: Double) -> ColorValue {
        ColorValue(red: red, green: green, blue: blue, alpha: value)
    }

    public var swiftUIColor: Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }
}