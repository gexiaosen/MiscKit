import Foundation

/// 缓存遇到系统内存压力时的统一回收点。
///
/// 各图片缓存（应用图标、文件缩略图、流量监控图标）在初始化时注册一个清理闭包；
/// 系统发出内存压力 `.warning` / `.critical` 通知时统一清空——这些缓存都能按需重建，
/// 清掉只会让下一次显示多一次后台加载，不会丢数据。
@MainActor
public final class CachePressureCenter {
    public static let shared = CachePressureCenter()

    private var handlers: [UUID: () -> Void] = [:]
    private var source: DispatchSourceMemoryPressure?

    private init() {
        let source = DispatchSource.makeMemoryPressureSource(
            eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            Task { @MainActor in self?.tighten() }
        }
        source.resume()
        self.source = source
    }

    /// 注册清理闭包；返回的 token 可用于注销（缓存自身长期存在时一般不注销）。
    @discardableResult
    public func register(_ handler: @escaping () -> Void) -> UUID {
        let token = UUID()
        handlers[token] = handler
        return token
    }

    public func unregister(_ token: UUID) {
        handlers.removeValue(forKey: token)
    }

    /// 清空所有已注册缓存。内存压力到来时自动调用；测试也可直接调用。
    public func tighten() {
        for handler in handlers.values { handler() }
    }
}