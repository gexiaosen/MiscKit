import AppKit

/// NSImage 的粗略像素成本（字节）：按最大位图的 宽 × 高 × 4 估。
/// 给 NSCache 的 `totalCostLimit` 当计量单位——位图按像素占内存，按「张数」封顶挡不住大图。
func imagePixelCost(_ image: NSImage) -> Int {
    var pixels = 0
    for rep in image.representations {
        pixels = max(pixels, rep.pixelsWide * rep.pixelsHigh)
    }
    if pixels <= 0 {
        pixels = Int(image.size.width * image.size.height)
    }
    return max(pixels, 1) * 4
}