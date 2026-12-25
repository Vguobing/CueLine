# CueLine 地基：AI 与上架（端口规划）

> 缘起：2026-12-26 用户原话整理——「半年以后会考虑上架赚钱，AI 应该是核心」「地基这一块在最初就考虑好，该留的端口就留好，避免后续尴尬」。
> 状态：**地基第一批已落地（V0.0.045，2026-12-26，用户批准「按照你的建议来」）**：`CueCore/ScriptAssistant.swift`、`CueCore/Entitlements.swift`（+ FoundationPortTests 7 条，CueCore 共 55 测试）、`ScriptItem` 加 `revision/isArchived` + `ScriptSchemaV1/ScriptMigrationPlan`、`CueLine/Resources/PrivacyInfo.xcprivacy`。其余「到点做」。

## 1. 用户的想法（整理成四句）

1. **时间表**：约 6 个月后（2027 年年中）考虑上架收费；此前先把体验做扎实。
2. **判断**：AI 是未来软件的基础设施，CueLine 的 AI 价值点首先是**润色稿件**与**违规词检测**，以及由此延伸的智能断句、起标题等。
3. **要求**：架构上提前留好"插座"，以后插 AI、插付费不用推倒重来。
4. **底线不变**：提词 / 跟读 / 录制这条核心链路继续 100% 设备本地、零账号、零上传——这是 CueLine 的隐私卖点，AI 只能增强"写稿改稿"，不能污染"读稿拍摄"。

## 2. 三条总原则（后面所有决定都回头看这三条）

1. **本地是卖点，AI 是加分项。** 核心链路永远免费、离线、端侧；AI 出错不影响录视频。
2. **AI 端侧优先。** 能本地规则的（违规词词典、标点断句）用规则；需要语言理解的先走 Apple 端侧模型（iOS 26+ Foundation Models，免费、不上传）；确实要云端的（更强模型、跨端一致），只走自建代理 + 用户显式同意。
3. **收费点只有一个入口。** 任何"Pro 才解锁"的判断都走 `EntitlementProvider` 协议，不散落在界面代码里；以后接 StoreKit 只换实现。

## 3. 用户旅程 × AI 触点

| 触点 | AI 能做什么 | 放哪 | 端侧/云 | 免费/Pro（建议） |
|---|---|---|---|---|
| 写稿 / 改稿 | 润色（口语化、去书面腔、长短句、断句气口） | 稿件编辑页「AI 助手」 | 端侧模型优先，云兜底 | 基础免费额度 + Pro 不限 |
| 写稿 / 改稿 | 违规词 / 敏感词检测（广告法极限词、平台禁用词） | 编辑页 + 稿件库角标 | 本地词典（离线、零延迟、零成本）→ 云深度检测 | 本地词典免费；深度检测 Pro |
| 写稿 / 改稿 | 智能断行（按标点气口，7–11 字/行） | 编辑器一键 / 显示设置开关 | **本地规则**（不依赖 AI，详见待办 2） | 免费 |
| 写稿 / 改稿 | 起标题、摘要、字数统计 | 编辑页 | 端侧模型 | Pro |
| 提词中 | 不做 AI（实时性 + 隐私） | — | — | — |
| 录完 | 自动字幕、合规复检 | 远期 | 云 | 以后再说 |

> 结论：AI 的落点是**稿件编辑器**和**稿件库**，不碰提词画布和跟读引擎。

## 4. 要留的「端口」（插座清单）

### 4.1 AI 能力端口：`ScriptAssistant` 协议（最重要）

放在 `CueCore`（纯 Swift、可单测、不依赖 UIKit/网络），界面只认识协议和结果模型：

```swift
public enum AssistantCapability: String, Sendable, CaseIterable {
    case polish, complianceCheck, autoSegment, titleSuggest
}

public struct AssistSuggestion: Identifiable, Sendable {
    public let id: UUID
    public let originalRange: Range<Int>?             // 针对原文哪一段（UTF-16 偏移，NSRange 口径）
    public let replacement: String                    // 建议改成什么
    public let note: String                           // 为什么（给用户看的一句话）
    public let severity: Severity                     // .info / .warning / .blocker（违规词用）
}

public protocol ScriptAssistant: Sendable {
    var id: String { get }                  // "rules" / "foundation-models" / "cloud"
    var displayName: String { get }
    var requiresNetwork: Bool { get }
    var requiresUserConsent: Bool { get }
    var capabilities: Set<AssistantCapability> { get }
    func suggest(_ request: AssistRequest) async throws -> [AssistSuggestion]
}
```

- **实现顺序**（同一协议，逐个替换/叠加，界面不动）：
  1. `RuleBasedAssistant`（现在就能做）：本地违规词词典 + 标点断句。零成本、可离线、可测试。
  2. `FoundationModelsAssistant`（iOS 26+ 设备）：Apple 端侧基础模型做润色/起标题；设备不支持时自动降级到规则版并提示。
  3. `RemoteLLMAssistant`（Pro）：走自建代理 → 云端大模型；`requiresNetwork = true`、`requiresUserConsent = true`。
- **注册表**：`AssistantRegistry.default` 按「设备能力 + 用户开关 + 权益」挑实现；界面永远只调用 `registry.assistant(for: .polish)`。
- **UI 形态**（以后做）：编辑页右上角「AI」→ 底部 sheet 列出建议卡片（原文 / 建议 / 原因）→ 单条「采纳 / 忽略」或「全部采纳」，采纳才改原文。

### 4.2 付费 / 权益端口：`EntitlementProvider`

```swift
public enum ProFeature: String, CaseIterable, Sendable {
    case aiPolish, aiComplianceDeep, aiTitle, cloudSync, proThemes, batchImport
}

public protocol EntitlementProvider: Sendable {
    var isPro: Bool { get }
    func isUnlocked(_ feature: ProFeature) -> Bool
}

/// 开发期实现：全部解锁。上架前换成 StoreKit 2 实现，其余代码一行不改。
public struct FreeAllEntitlements: EntitlementProvider { ... }
```

- 上架时新增 `StoreKitEntitlementProvider`（StoreKit 2：`Product.products(for:)`、`Transaction.currentEntitlements`、`Transaction.updates` 监听），付费墙 `PaywallView` 也只读这个协议。
- **免费 / Pro 分界线（建议）**：提词、跟读、固定速度、录制、基础显示设置、本地规则断句、本地违规词词典 —— 永久免费；AI 润色、违规词深度检测、起标题、云同步、高级主题 —— Pro。
- **用量计量**：`UsageMeter`（本地记录 AI 调用次数/字符数，按天/按月），给免费额度与后端限流用。
- 定价、订阅 vs 买断，到上架前再调研定，不写死在代码里（全部读 `Product`）。

### 4.3 数据模型端口（SwiftData）

`ScriptItem` 现在只有 `title / content / updatedAt`。建议现在就补三个**默认值齐全、零迁移成本**的字段：

| 字段 | 类型与默认值 | 为什么现在加 |
|---|---|---|
| `createdAt` | `Date = .now` | 同步、排序、统计都要 |
| `revision` | `Int = 1` | 以后云同步冲突判定 |
| `isArchived` | `Bool = false` | 软删除（以后要"回收站"与同步删除标记） |

- 约定：**不要用 `@Attribute(.unique)`**（与 CloudKit 不兼容）、新增字段一律带默认值。
- 启用 `VersionedSchema`（SchemaV1）+ 空的 `SchemaMigrationPlan` 壳子，以后加字段/改结构走正规迁移。

### 4.4 同步端口（只留约束，不写代码）

- 首选路线：SwiftData + CloudKit 私有库（`ModelConfiguration(cloudKitDatabase: .automatic)`），零后端。
- 现在只做上面 4.3 的约束（默认值、无 unique），不写任何同步代码。
- 若以后做账号体系：Sign in with Apple + CloudKit，不自己做密码。

### 4.5 网络 / AI 后端边界（安全红线）

- **API Key 绝不放进 App 包**（会被扒）。云端 AI 一律：`App → 自建代理（鉴权、限流、内容审核、计费）→ 大模型`。代理可以用 Cloudflare Workers / 轻量服务器，几百行以内。
- 隐私：云端 AI 默认关；首次开启弹明确同意书（"你的稿件文本将发送到服务器用于润色，不用于训练"）；关闭时自动降级端侧；隐私政策与 App Store 隐私标签同步改。
- 国内合规要点（上架中国区时）：
  - 面向公众提供生成式 AI 功能，需使用**已完成备案的模型服务**（或走端侧模型/本地规则，风险最低）；
  - 《人工智能生成合成内容标识办法》要求 AI 生成内容带标识；CueLine 的 AI 用于"改写用户稿件"，建议在采纳处标注「AI 润色」；
  - 云端方案需接入内容安全审核接口（涉政/涉黄/违禁）；本地违规词词典本身即是审核工具；
  - 海外区上架不受上述办法约束，但同样要过 Apple 审核（AI 生成内容需有举报/过滤机制）。

### 4.6 上架合规硬材料（现在可做前两项）

- `PrivacyInfo.xcprivacy`（App 隐私清单，App Store 硬性要求）：当前只用到 `UserDefaults`（required-reason API → `CA92.1`），声明无追踪、无数据收集。**现在就能加，零风险，以后上云 AI 再改声明。**
- 权限文案（麦克风 / 语音识别 / 相机 / 相册）已就绪且与实现一致。
- 上架前准备：隐私政策 URL、用户协议、支持页（可放 GitHub Pages）、App 隐私标签（当前「不收集数据」）、年龄分级、类别（摄影与录像 / 效率）、简体中文为主。
- 内购：StoreKit 2；自动续费订阅需在 App 内提供管理订阅入口与条款链接；不得引导 App 外支付。
- 上架流程：TestFlight 内部测试 → 外部测试（需 Beta 审核）→ 提交 App 审核。
- **开源归属**：MIT 要求的版权声明留在仓库 `THIRD-PARTY-NOTICES.md`（已落盘），不占 App 界面；App Store 的"第三方内容"无需申报。

### 4.7 遥测端口（可选，原则先行）

- **不引入第三方统计 SDK**（Firebase 之类）—— 会打破「零上传」定位。
- 系统自带的 MetricKit（崩溃/卡顿/耗电）可直接用，数据不经过我们。
- 需要产品数据时：App Store Connect 的 App 分析已够用；要细粒度再自建匿名统计（opt-in、可关）。

### 4.8 工程目录边界（建议）

```
CueCore/Sources/CueCore/ScriptAssistant.swift   ✅ 已落：协议 + 结果模型 + RuleBasedAssistant 骨架（纯逻辑，swift test 可测）
CueCore/Sources/CueCore/Entitlements.swift      ✅ 已落：ProFeature + EntitlementProvider + FreeAllEntitlements
CueLine/Services/Assistant/                     （以后）FoundationModelsAssistant.swift, RemoteLLMAssistant.swift
CueLine/Services/Commerce/                      （以后）StoreKitEntitlementProvider.swift, PaywallView
CueLine/Services/Analytics/                     （可选）NoopAnalytics.swift
```

- 约定：`CueCore` 不引入网络 / StoreKit / UIKit 依赖，保持 `swift test --enable-xctest` 纯本地。

## 5. 六个月时间线（建议，随进度调整）

| 时间 | 阶段 | 内容 |
|---|---|---|
| 现在 – 2027.01 | **体验精修** | 待办 1–3（文字位置 / 自动断行 / 动态声波）+ 待办 4 工具条与录制键改版（见 `docs/设计-底部工具条与录制键.md`）+ Phase 5 验收基建 |
| 2027.01 – 02 | **地基第一批** | 4.1 协议与结果模型、4.2 权益协议 + FreeAll、4.3 模型字段与版本化 schema、4.6 `PrivacyInfo.xcprivacy` —— 都是小改动、无界面变化 |
| 2027.02 – 03 | **AI 1.0（端侧）** | 本地违规词词典 + 标点智能断行（规则版）+ 编辑页 AI 建议卡片；iOS 26+ 端侧润色试点 |
| 2027.03 – 04 | **商业化准备** | StoreKit 2 接入、付费墙、云 AI 代理与合规评估（是否做、用哪家备案模型）、同步评估 |
| 2027.04 – 05 | **上架材料** | 隐私政策 / 支持页 / 截图 / 文案 / TestFlight 内测与修 bug |
| 2027.06 | **提审上架** | 先中国区还是先海外、定价与促销，到点拍板 |

## 6. 「现在做 / 到点做 / 不做」清单

**现在做（零界面变化、成本很小）——✅ 全部已落（V0.0.045）**
- [x] `ScriptAssistant` 协议 + `AssistRequest / AssistSuggestion / AssistantCapability / AssistSeverity` 模型 → `CueCore/Sources/CueCore/ScriptAssistant.swift`（+ FoundationPortTests 单测）
- [x] `RuleBasedAssistant` 骨架 → 同文件（id "rules"，capabilities [.autoSegment, .complianceCheck]，suggest 暂返回 []，AI 1.0 填词典与断句规则）
- [x] `EntitlementProvider` + `ProFeature` + `FreeAllEntitlements` → `CueCore/Sources/CueCore/Entitlements.swift`（放 CueCore 便于单测；StoreKit 2 实现以后放 App 层）
- [x] `ScriptItem`：`createdAt` 原有；新增 `revision: Int = 1`、`isArchived: Bool = false`；`ScriptSchemaV1`（VersionedSchema）+ `ScriptMigrationPlan`；`CueLineApp.init` 手动 `ModelContainer(for: schema, migrationPlan:, configurations:)`（SwiftUI `.modelContainer(for:)` 没有 migrationPlan 参数）。真机旧数据轻量迁移已验（macOS 27 SwiftData 脚本模拟旧 store → 迁移后数据在，revision=1/isArchived=false）
- [x] `PrivacyInfo.xcprivacy` → `CueLine/Resources/PrivacyInfo.xcprivacy`（xcodegen 自动入 Resources，已确认打进 bundle）：无追踪、不收集数据；Required Reason 两项：`UserDefaults/CA92.1`（@AppStorage）+ `SystemBootTime/35F9.1`（SpeechBackend 用 `ProcessInfo.systemUptime` 做音量节流）

**到点做**：StoreKit 2、付费墙、云 AI 代理、端侧润色、违规词词典内容、CloudKit 同步、账号（如需要）。

**不做**：第三方统计 SDK；客户端直连大模型 API；在跟读/提词链路里塞 AI；自建账号密码体系。

## 7. 以后需要用户拍板的（不着急）

1. 收费模式：订阅（月/年）还是买断，还是二者都要？定价区间？
2. 免费额度：AI 润色免费几次/天？
3. 云 AI 供应商：只用国内已备案模型，还是海外区单独接海外模型？
4. 要不要账号 / 跨设备同步？
