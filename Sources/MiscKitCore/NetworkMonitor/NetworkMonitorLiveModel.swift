import Foundation
import Observation

/// 实时条的界面状态：面板可见时才把每秒读数推给 SwiftUI，关着时只更新 latest 给菜单栏用。
/// 「正在用网」的三槽位记在这，不随每次页面切换重排。
@MainActor
@Observable
public final class NetworkMonitorLiveModel {
    public var live = TrafficLive()
    /// 按 App 连接统计是否可用（私有框架失效时降级）；只在状态真变了才通知 SwiftUI。
    public private(set) var available = true
    @ObservationIgnored public var latest = TrafficLive()
    @ObservationIgnored public var isVisible = false
    @ObservationIgnored public var slots = TrafficActiveSlots()

    public init() {}

    public func receive(_ snapshot: TrafficLive) {
        latest = snapshot
        slots.update(snapshot.active, now: Date())
        if available != snapshot.available {
            available = snapshot.available
        }
        if isVisible {
            live = snapshot
        }
    }

    /// 面板进入流量工作区：立刻用最新一帧填上，不等下一秒的 tick。
    public func reveal() {
        live = latest
        if available != latest.available {
            available = latest.available
        }
        isVisible = true
    }

    public func hide() {
        isVisible = false
    }
}