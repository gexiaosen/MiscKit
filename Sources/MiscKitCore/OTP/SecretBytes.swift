import Foundation

/// 密钥字节的容器：最后一个引用释放时清零。
///
/// Swift 的 `Data` / `String` 会在编码、解码、UI 文案之间悄悄复制，系统框架也不保证释放后
/// 立即抹掉内存，所以这里只能做**我们能控制的那一份**：导入解析出来的密钥、等待写进
/// Keychain 的那一小段时间。`data` 访问会返回一份副本，调用方用完即弃；不要把副本长期
/// 存在属性里。
public final class SecretBytes: @unchecked Sendable, Equatable {
    private var bytes: [UInt8]

    public init(_ data: Data) {
        bytes = Array(data)
    }

    public var data: Data {
        Data(bytes)
    }

    public var count: Int { bytes.count }
    public var isEmpty: Bool { bytes.isEmpty }

    public func wipe() {
        for index in bytes.indices { bytes[index] = 0 }
    }

    deinit {
        wipe()
    }

    public static func == (lhs: SecretBytes, rhs: SecretBytes) -> Bool {
        lhs.bytes == rhs.bytes
    }
}
