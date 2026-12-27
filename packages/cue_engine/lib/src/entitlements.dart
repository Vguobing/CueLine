// 付费 / 权益端口（移植自 `CueCore/Entitlements.swift`）
// 约定：任何「Pro 才解锁」的判断都走 EntitlementProvider，不散落在界面代码里。
// 上架时在应用层加 StoreKit 2 / Play Billing 实现，其余代码一行不改。

/// 需要 Pro 权益才能解锁的功能
enum ProFeature {
  aiPolish,
  aiComplianceDeep,
  aiTitle,
  cloudSync,
  proThemes,
  batchImport,
}

/// 权益端口：界面 / 服务只读这个接口
abstract interface class EntitlementProvider {
  bool get isPro;
  bool isUnlocked(ProFeature feature);
}

/// 开发期实现：全部解锁。上架前换成真实计费实现，调用方不变。
class FreeAllEntitlements implements EntitlementProvider {
  const FreeAllEntitlements();

  @override
  bool get isPro => true;

  @override
  bool isUnlocked(ProFeature feature) => true;
}
