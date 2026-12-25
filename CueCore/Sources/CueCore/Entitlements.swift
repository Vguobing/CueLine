import Foundation

// 付费 / 权益端口（docs/地基-AI与上架.md §4.2）
// 约定：任何「Pro 才解锁」的判断都走 EntitlementProvider，不散落在界面代码里。
// 上架时在 App 层加 StoreKit 2 实现（StoreKitEntitlementProvider），其余代码一行不改。

/// 需要 Pro 权益才能解锁的功能
public enum ProFeature: String, Sendable, CaseIterable {
    case aiPolish
    case aiComplianceDeep
    case aiTitle
    case cloudSync
    case proThemes
    case batchImport
}

/// 权益端口：界面 / 服务只读这个协议
public protocol EntitlementProvider: Sendable {
    var isPro: Bool { get }
    func isUnlocked(_ feature: ProFeature) -> Bool
}

/// 开发期实现：全部解锁。上架前换成 StoreKit 2 实现，调用方不变。
public struct FreeAllEntitlements: EntitlementProvider {
    public init() {}

    public var isPro: Bool { true }

    public func isUnlocked(_ feature: ProFeature) -> Bool { true }
}
