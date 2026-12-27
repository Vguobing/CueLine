# cue_engine — CueLine 跨平台核心引擎（纯 Dart）

`CueCore`（Swift 包，iOS 原生版用）的纯 Dart 移植。零 Flutter / 零平台依赖：Flutter（iOS / Android）应用、
Dart 命令行单测都能直接 `import 'package:cue_engine/cue_engine.dart'`。

## 模块对照（Swift → Dart）

| CueCore（Swift，参照） | cue_engine（Dart） | 说明 |
|---|---|---|
| `ScriptIndex.swift` + `TextNormalizer` + `PhoneticKey` | `src/script_index.dart`、`src/text_normalizer.dart`、`src/phonetic_key.dart` | 归一化（全角→半角→繁转简→小写→独立数字转中文→去标点）、分词（中文逐字 / 英文整词 / 数字逐位）、拼音音近键、段落切分 |
| `FollowMatcher.swift` | `src/follow_matcher.dart` | 极简跟读对齐：近处精确 → 前方模糊（LCS）→ 跳段找回 |
| `FollowEngine.swift` | `src/follow_engine.dart` | 单一游标状态（等待中 / 跟随中 / 已读完）、手动接管、重置、诊断快照、事件上限 200/快照 50、静音阈值 1.2s |
| `ScrollPhysics.swift` | `src/scroll_physics.dart` | 临界阻尼弹簧 `FollowSpring`、连续目标 / 锚点 / 行反推 `ScrollTarget` |
| `SmartLineBreak.swift` | `src/smart_line_break.dart` | 按气口智能断行（整数 0.01 unit 运算、前向/后向合并、超长均衡切分、手打换行硬边界） |
| `BeautyTuning.swift` | `src/beauty_tuning.dart` | 美颜参数映射（磨皮/美白/清晰）、肤色软掩膜 `skinWeight`、32³ 肤色 LUT（`Float32List`） |
| `ScriptAssistant.swift` | `src/script_assistant.dart` | AI 能力端口：`ScriptAssistant` 接口、`RuleBasedAssistant` 骨架、建议/请求模型 |
| `Entitlements.swift` | `src/entitlements.dart` | 付费权益端口：`ProFeature`、`EntitlementProvider`、`FreeAllEntitlements` |
| —（生成数据） | `src/generated/pinyin_data.dart`、`src/generated/t2s_data.dart` | 由 `tool/gen_maps.swift` 用 macOS CoreFoundation 生成，与 Swift 系统变换逐字一致 |

## 测试（`dart test` → 81 条全过）

- **68 条**：逐条移植自 CueCore 的纯逻辑 XCTest（FollowMatcher 5、Token 域 9、归一化/索引 3、
  FollowEngine 控制 7、ScrollPhysics 10、SmartLineBreak 12、BeautyTuning 14、AI/权益端口 7、TDD 契约 1）。
- **13 条对拍**（`test/golden_test.dart`）：用 CueCore 的 **Swift 真实实现** 生成 `test/golden/cuecore_golden.json`
  （20 组归一化、534 个汉字拼音、23 份稿件的分词/范围/分段、220 组 `follow` 用例 × 全部游标位置（>5000 次调用）、
  108 组断行、1331 格肤色网格 + 27 组参数映射 + LUT 总和/抽样、9 条弹簧轨迹 + 144 组连续目标 + 120 组行反推），
  Dart 侧逐项比对一致。

> 原 CueCore 的 81 条 XCTest = 68 条纯逻辑 + 12 条 `AppLayerContractTests`（检查 iOS App 的 **Swift 源码文本契约**，
> 无法移植到 Dart；M3 做 Flutter 界面时会以等价方式重写）+ 1 条 `DumpTests`（只打印 token 的辅助用例，
> 已被对拍向量取代）。

### 已知的表示差异（不影响行为）

- Swift `Float`（32 位）→ Dart `double`（64 位）：`skinWeight`/LUT 单点误差 ~1e-7（对拍容差 1e-5 / 1e-6，
  LUT 总和容差 0.05）；LUT 输出用 `Float32List` 存储，与 Core Image 的 Float32 输入一致。
- Swift `Date`/`UUID` → Dart `DateTime`/`generateUuidV4()`；`NSLock` → Dart 单 isolate 内同步方法，无锁。
- 繁转简为逐字映射表（macOS 系统变换在 0x20–0xFFFF 上逐字扫描无多字映射）。

## 常用命令（在 `packages/cue_engine` 目录）

```bash
dart pub get                 # 拉依赖（characters + test）
dart analyze                 # 静态检查
dart test                    # 81 条测试（68 移植 + 13 对拍）

# 重新生成 拼音表 / 繁转简表（表已提交，一般不用重跑）
swift tool/gen_maps.swift lib/src/generated

# 重新生成对拍向量（在仓库根目录；需要 macOS + Xcode 命令行工具）
swiftc -o /tmp/cuecore-golden CueCore/Sources/CueCore/*.swift packages/cue_engine/tool/golden_dump/main.swift
/tmp/cuecore-golden packages/cue_engine/test/golden/cuecore_golden.json
```
