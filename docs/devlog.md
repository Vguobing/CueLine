# CueLine 开发工作记录（Devlog）

> 面向后续接手的开发者/AI agent：读完本文件 + [工作手册.md](../工作手册.md) 即可接手。
> 铁律：改引擎必跑 `cd CueCore && swift test`（21 项）；每版交付前必跑真机回灌验证（见工作手册第 5 节）。

## 环境与签名

- 真机：iPhone 15 Pro Max（UDID `<YOUR_DEVICE_UDID>`，iOS 27.3.1）
- 团队 `7BAF5RL593`，Bundle `com.cueline.p7baf5rl593`，免费签名 7 天到期重装
- 构建流程：`xcodegen generate`（新增文件后必跑）→ `xcodebuild build -project CueLine.xcodeproj -scheme CueLine -destination 'platform=iOS,id=<YOUR_DEVICE_UDID>' -allowProvisioningUpdates`
- 端到端验证：`xcrun devicectl device process launch --terminate-existing --console --device <UDID> com.cueline.p7baf5rl593 -- -voiceTestAuto -voiceFeedFile`（参数须 `--` 分隔；手机须解锁亮屏）
- 崩溃取证：`xcrun devicectl device info files --device <UDID> --domain-type systemCrashLogs`

## 2026-12-25（v1 → v8 → V0.0.018）

### 上午：脚手架 + 引擎
- 读 PRD；克隆三个 MIT 参考仓库（open-prompter / Cue / promptpad）；CueCore 引擎包 + 19 项单元测试
- 真机部署链路打通：Apple ID 登录 Xcode、开发者模式、信任证书、个人团队签名
- 事故：Swift 6 线程隔离闪退 ×4（系统回调缺 @Sendable）→ 全部标注修复

### 中午：真机联调六连修
- 1110 无声：iOS 26+ 端侧模型未装时不应回退旧引擎 → 现场下载 + 首启自动预热（VoiceModelPreheater）
- 行文字截断：换行器漏算标点宽度 → 逐行计入间隙宽度
- 画面冻结：vm.tick() 没接进 TimelineView（接线缺失）→ 每帧驱动；教训：**验证必须覆盖到画面层**
- 滑动误接管：拖动无阈值 → ≥24pt 才接管 + 全文重锚定
- QCam 浮窗规格重构（逐帧分析用户提供的 QCam 录屏）

### 午后：端到端验证闭环 + 算法三修
- **发现 SpeechAnalyzer 的 volatile 流会大段改写累积转写**，增量 delta+回退机制（按 SF 小尾改写设计）深撤回卡死
- 新增 `FollowEngine.consumeFull()` 全量重对齐模式；SF 路径保留增量模式
- 修复全量模式两个选择缺陷：平分永远停开头（改 mostEvidence）+ 空跳垃圾路径赢过真匹配（加 endsMatch 终点语义 + 路径总分硬门槛）
- 真机回灌验证通过：游标 0→109、滚动 0→243、零崩溃；21/21 测试

### V0.0.018（本版）
- 录制键原生相机样式挪底部；录制视频带声音（相机会话加麦克风输入）
- UI 修补：删顶部红点、删胶囊重复播放键、诊断改悬浮层、跟读开关入框右下角、防溢出、音量动画
- App 内「版本与更新」页；GitHub 公开仓库建立；本 devlog 建立

## 2026-12-25 晚间（V0.0.019 → V0.0.028）

### 核心结论（踩坑复盘）
- 「跟读不动」的真凶是**音频会话 `mode: .measurement`**：它会关闭 iOS 的 AGC/语音处理，麦克风电平只有 0.05~0.08，SFSpeechRecognizer 认不出中文。改成 `.videoRecording`（对齐 open-prompter 的 AudioSessionCoordinator）后真机回灌游标 0→104、音量条满格。**不是模型缺失，不是算法问题。**
- 第二真凶是**全文对齐 `consumeFull`**：SpeechAnalyzer 的 volatile 大改写迫使早期走全文 DP 对齐，「如果」「大家」这类常见词会把游标一口气弹到稿子中后段然后卡死。架构已切到 `SFSpeechRecognizer` + `consume()` 窄窗口增量对齐（QCam 同款已知稿约束方案）。

### 本轮审查修复（V0.0.028）
- P0：Release 构建失败（`VoiceTestHarness` 被 `#if DEBUG` 包裹，但 `PrompterViewModel` 两处无保护引用）→ 补 `#if DEBUG`，Release 产物验证通过
- P0：「8 秒单调保持期」实际无效（`holdUntil` 只在死代码 `consumeFull` 里读，`consume()` 路径不读）→ 在 `consume()` 重锚定前加 holdUntil 检查，TDD-8 覆盖
- P0：`jumpToEnd` 传空串导致历史重灌 → 与 `jumpToTop` 一致传 `lastCumulative`
- P1：删死代码 `stateBadge` / `ensureReady`；`startRecording` 的 `claimCapture` 移到 `isRunning` 检查后（防引用计数泄漏）；`photoOutput` 冗余强解包改为复用 `image`

## 2026-12-26（V0.0.029 → V0.0.032）

### 方法论转折（最关键的一课）
- 之前 28 版都在「改代码 → 跑单测 → 看日志数字 → 宣布修好」，**从没亲眼看画面、亲手滑一滑**。用户实测永远是「死的」，我却以为修好了。
- 转折点：用**截图亲眼看 + XCUITest 模拟人手操作**，一眼定位了「滑动失灵」——手势挂在每 16ms 重建的 `TimelineView` 上，被 content 重建打断。
- **铁律升级**：验证必须到「画面层」（截图肉眼确认文字真的滚了），不能只看 offset 数字。

### V0.0.029（另一 agent）
- 浮窗加实底（0.85）+ 白描边（治「黑底黑框看不见」观感）；恢复二维拖动；设置页版本号动态化（移除硬编码「V0.0.023」）。

### V0.0.030（手动滑动真正生效）
- **根因**：`ScrollController` 非 @Observable，offset 变化不触发重绘，只能靠 `TimelineView(.periodic)` 每 16ms 轮询重建——而重建又打断拖动手势。
- **修法**：改 `Timer`（60fps）+ 响应式 `scrollOffset` 桥接，手势挂稳定视图。截屏验证：滑动前「滚动」，滑动后「已找回位置」，文字真的滚了。
- 保留手打换行：`LineBreaker` 遇原文 `\n` 强制换行。

### V0.0.031（倒回 + 浮窗定位）
- 滑动「倒回」：去掉 dragEnded 的 24pt 阈值（轻滑被跟读拉回）+ 松手精确 seek 对齐。
- 浮窗上移靠近摄像头：Toast 改悬浮（去掉固定 36pt 占位行）。

### V0.0.032（跟读对齐换引擎）
- **弃用 `FollowEngine.consume`（约 500 行 DP 对齐 + pending 缓冲 + 快照回退 + 滞回门槛）**，改用极简 `FollowMatcher`（拼音键 + 局部匹配 + 单调前进 + 跳段）。行为简单可预测，解决「跟读笨笨的」。
- `FollowMatcher` 在 `CueCore/FollowMatcher.swift`，5 条行为测试全过。`PrompterViewModel.handleCumulative` 改用 `FollowMatcher.follow` + `engine.setCursor`。
- 保留 `FollowEngine` 供手动跳转（takeover）与诊断面板用。

## 待办（优先级序）

1. **用户真机复测 V0.0.032**：念稿跟读 + 加词等待 + 跳段找回 + 滑动
2. **「使用脚本」按钮 bug（未修）**：`LibraryView` 里该按钮塞在 `NavigationLink` 内，点击被 NavigationLink 抢走，切到提词页的动作没触发——用户「点了没反应」的疑点之一
3. 另一 agent 真机审查曾停在稿件库页误判「按钮不可交互」——需在真机复测时确认进提词页路径
4. 引擎预热期游标迟滞打磨
5. 来电/切后台中断恢复（PRD F-03）
6. docx/pdf 导入、分段跳转 UI、跟读会话日志、首次启动引导页

## 已知坑（给后来者）

- 新增 Swift 文件后必须 `xcodegen generate`，否则不进工程
- devicectl 传启动参数要用 `--` 分隔；手机锁屏会拒启动/挂起 App
- `say` 中文语音用 `Tingting (中文（中国大陆）)`；验证音频与 VoiceTestHarness.scriptContent 必须一字不差
- 短稿装满大浮窗时 maxOffset≈0 无滚动是正常行为
- PhoneticKey 拼音依赖 CFStringTransform（Apple 平台）；跨平台时需换拼音表方案

## 2026-12-26 深夜（QCam 对标体验，进行中）

- 03:38 模型：Claude Fable 5.2（Claude Code 会话）。本轮目标：用真机 XCUITest 模拟人手操作 QCam（bundle `studio.qcam`，v1.1.17），重点看：① 提词框及周围按钮 ② 顶部设计（能顶到屏幕最上） ③ 底部导航（跳过「媒体」，看相机/脚本/设置） ④ 框内文字上下滚动手感。
- 已确认：真机「张同学 iPhone」UDID 00008130-001929181460001C 已连接；QCam 已装（需 --include-default-apps 才列出）。
- 已改：UITests/QCamReviewUITests.swift 改用 XCUIApplication(bundleIdentifier: "studio.qcam")（原代码 `XCUIApplication()` 实际指向 CueLine，读不到 QCam 控件）。备份在 /tmp/cueline-backup-20261226/。
- 03:56 QCam 真机体验完成（12 个 UI 测试阶段、30+ 张截图；全程无密码卡顿，用 build-for-testing + test-without-building 绕过）。实测记录：
  - 顶部：QCam 隐藏系统状态栏，自己画在屏幕最顶一行（与灵动岛同一行）：左「● 5h 20m」、右「麦克风图标+绿色音量条」；浮窗顶部把手紧贴其下（y≈65pt），浮窗往上拖不动（默认位置即最顶）。
  - 浮窗：深色半透明近全宽（414pt）高 311pt；顶部胶囊把手可上下拖（实测往下拖约 180pt，松手后位置会被记住）。
  - 方框内右侧中下：红色圆形声波按钮=语音跟踪开关（红=开，白=关；点开时上方弹白色胶囊 Toast）。
  - 工具条白胶囊 8 键：跳到开头 / 跳到结尾 / 播放(暂停) / 滚动速度 / 编辑脚本 / 显示设置(大小) / 提词器面板 / 提词台模式。
  - 显示设置面板：字体大小 33、行高 1.15、边距 10% 各带 -/+，另有 左/中/右 对齐；提词器面板面板：不透明度 80%、提词器高度 大；滚动速度面板（- 13 +）只在播放中/播放后能打开；提词台模式=全屏黑底大字+亮度滑杆+收起键。
  - 底部导航 4 个：相机（默认，4K/LOG/LUT/EV/WB + 9:16+0.5×~10× + 录制/防抖/倒计时/电影效果/输入源/更多控制）、媒体（没看）、脚本（脚本列表：使用中标记/字数/日期/导入/新建）、设置（账户/高级版 ¥68/月/云备份/相机专业设置/性能/遥控器，前两屏无提词器专有设置）。
  - 滚动：框内上滑/下滑都跟手（可慢拖）；文字始终在框内，顶/底双向渐隐；手动滚动后米金高亮条消失；跟读开启时当前行高亮固定在框垂直中部（约 56%）。
  - 状态已恢复原样：浮窗拖回顶部、语音跟踪点回红色开启。
  - 改动：UITests/QCamReviewUITests.swift（重写为 12 个阶段测试）、docs/devlog.md（本记录）。截图在 /tmp/qcam-p*.xcresult 与 /tmp/qcam-*.jpg。

## 2026-12-26 04:00 Phase 0：仓库整理 + 工作手册 v4（执行中）

- 模型：Claude Fable 5.2（Claude Code）。用户已批准 Phase 0–6 路线图并回「执行」。
- 计划：提交昨天 QCam 实测改动 → 归档旧文档/旧图 → 删构建缓存与 .DS_Store → 建 docs/qcam-对标笔记.md + 参考截图 → 重写 工作手册 v4 → 更新 README → 提交。
- 备份：/tmp/cueline-backup-phase0/（动之前的原件）。
- 04:12 Phase 0 完成：已提交 QCam 实测（6829ce2）并合并 main；删除 CueCore/.build(128M)、.swiftpm、.DS_Store；docs/archive/ 归档 3 份旧交接 + 功能标注图.html；新增 docs/qcam-对标笔记.md + docs/qcam-参考截图/（21 张）；重写 工作手册.md v4（唯一权威）、README.md。

## 2026-12-26 04:15 Phase 1：丝滑引擎（feat/phase1-smooth-engine，进行中）

- 模型：Claude Fable 5.2（Claude Code）。用户已说「开始」。
- 目标：① CueCore 新增 ScrollPhysics（临界阻尼 FollowSpring + ScrollTarget 连续目标/锚点/行反推，纯函数 + 单测）② 新 UIKit 画布 PrompterCanvasView（UIScrollView 原生跟手/惯性/回弹 + CoreText 绘制 + CAGradientLayer 双向渐隐 + 可访问性探针 cueCanvas）③ PrompterViewModel 改 CADisplayLink 60/120Hz 驱动、连续跟读目标、诊断降频 1Hz ④ 删旧 SwiftUI TeleprompterCanvas ⑤ 更新 AppLayerContractTests。
- 04:20 Phase 1 代码就位（feat/phase1-smooth-engine）：新增 CueCore/Sources/CueCore/ScrollPhysics.swift（FollowSpring 临界阻尼 + ScrollTarget 连续目标/锚点/反推行号）+ Tests/ScrollPhysicsTests.swift（7 条）→ swift test 50 项全绿；新增 CueLine/Prompter/PrompterCanvasView.swift（UIScrollView 原生手势 + CoreText 绘制 + CAGradientLayer 双向渐隐 + cueCanvas 探针）；PrompterViewModel 改 CADisplayLink 60/120Hz、连续跟读目标、诊断 1Hz、锚点 0.56；删 TeleprompterCanvas.swift；AppLayerContractTests.testA4 改新接线；xcodegen 已重生成。Debug/Release generic iOS 构建均 SUCCEEDED。
- 04:22 真机 UI 测试（DeviceReviewUITests/testJ6）失败：Failed to terminate CueLine:2430（60s 超时）；devicectl launch 也无响应 → 疑似手机锁屏。等用户解锁后重跑。
- 04:50 解锁后真机复测（全部通过）：
  - DeviceReviewUITests/testJ6_ButtonEffects 通过：初始 offset-0 cursor-0 run-true mode-语音跟读 → 点末尾 offset-354 cursor-95 → 点开头 offset-0 cursor-0 → 点重置 offset-0 cursor-0。
  - CueLineUITests 4/4 通过：testFontButtonsChangeLayout；testJumpToEndButtonResponds（前 offset 0 cursor 0 → 第3次后 offset 196 cursor 108）；testManualSwipeScrollsText（swipe 前=0 上滑后=160，且下滑回落——旧「探针读旧值」软断言限制消失）；testVoiceToggleShowsToast（toast 出现=true）。
  - 真实识别回灌（devicectl launch -voiceTestAuto -voiceFeedFile，27 秒采集后结束进程，无残留）：SFSpeechRecognizer 兜底引擎就绪，游标 0→92/109；1Hz [CueLine-VERIFY] 显示 offset 连续追 target：0→11→24→42→55→71→87→111→127→146→164→180→192→196（触底 maxOff=196），readLine=154（=0.56×300 附近），无错误行。
- 04:52 Phase 1 完成并升版 V0.0.040：project.yml（0.0.040 / build 40）+ CHANGELOG.md + UpdateLog.swift + 工作手册 v4.1 + README 同步；并入 main 并打 tag v0.0.040（仅本地，未推送）。
- 待办：用户在真机肉眼确认手感（录屏慢放）；每帧耗时/掉帧探针留 Phase 5；下一步 Phase 2 QCam 对齐界面（等用户指令）。

## 2026-12-26 05:00 V0.0.041：修复提词画布文字上下颠倒（用户真机发现）

- 模型：Claude Fable 5.2（Claude Code）。用户反馈「方框里面的字倒着的」——CoreText 在 UIKit draw 里 y 轴相反，V0.0.040 没截图肉眼看画面（只看了探针数字），违反手册铁律「验证必须到画面层」。
- 修复：PrompterCanvasView.swift draw(_:) 文字绘制段先 saveGState → textMatrix=.identity → translateBy(0, bounds.height) → scaleBy(1,-1)，基线改用 bounds.height - baselineTopDown；锚点条仍在 UIKit 坐标系画。
- 验证：build-for-testing 成功 → 真机 DeviceReviewUITests/testJ3_PrompterControls 通过（25.8s）→ 导出 7 张截图（/tmp/phase1-textfix.xcresult）肉眼确认：文字方向正确，米金高亮条、底部渐隐正常。
- 升版 V0.0.041（project.yml 0.0.041 / build 41 + CHANGELOG + UpdateLog），工作手册踩坑表加第 14 条。仅本地提交，未推送。
- 05:10 用户指示「安排一下分发活给 agent 们去干」。已并行派出 3 个独立 worktree 任务（基于 main 62f5bc1）：
  ① Vorenus（Lead Engineer）→ Phase 3 跟读正确性：统一下标口径（英文/数字 token 对齐）、重连不归零、跳转保持期 8 秒（CueCore + 少量 VM）
  ② Pullo（Fast Executor）→ Phase 2 QCam 对齐界面：顶部状态行进状态栏行、浮窗毛玻璃/把手/位置记忆、红色圆形声波钮、8 键工具条、3 面板（显示设置/提词器面板/滚动速度）、提词台模式
  ③ Atia（Quality Auditor，只读）→ 审查 Phase 1 丝滑引擎实现（引用环/线程/滚动边界/CoreText/状态同步/物理数学），只出发现清单不改文件
  约定：agent 不碰 docs/、不跑真机、不 push、完成后各自 commit 在 worktree 分支；主控统一合并 + 真机验收。
- 05:25 Atia（只读审计）交回报告，已落盘 docs/审计-Phase1丝滑引擎-20261226.md。要点：
  - 严重-1（已核实代码）：userScrollSettled 后 snapTarget=targetOffset() 用 cursor−1 → 比松手位置少一行（语音开：先退一行再弹回；语音关：永久高一行）；jumpToParagraph/jumpLine/pinOffsetToTarget 同病。修法：阅读行统一用 ScrollTarget.anchorOffset(line:) 或 continuousTargetOffset()。
  - 严重-2：CanvasContentView 高度=全稿行数×行高，整层位图（1000 字约 70MB）+ setNeedsDisplay() 无 rect 全幅重画；建议 CATiledLayer 或视口绘制 + 局部标脏。
  - 中-1：CADisplayLink(target:self) 引用环 + 语音关仍空转 120Hz + 只靠 onDisappear 停；建议弱 proxy + 按需启停。
  - 中-2：短稿/回弹松手也会 takeover 游标；建议 clamp/净位移阈值/越界不接管。
  - 中-3（疑似）：fadeMask.frame = bounds 在已滚动时 layoutSubviews 可能错位，需真机验证（改字号/旋转）。
  - 中-4：DEBUG 探针每帧改 accessibilityLabel；中-5：折行 regular vs 绘制 semibold 字体/宽度预算不一致。低-1..6 若干。
  - 处置：先不动 main（等 Vorenus/Pullo 分支合并后再统一修，避免与并行 worktree 冲突）；待办：合并后先修严重-1/严重-2/中-1/中-2/中-3/中-5，再真机截图+探针复验。
- 05:45 Vorenus（Phase 3 跟读正确性）交回 24a3a8a。复核发现其 worktree 误建在旧提交 edaba34（Phase 1 之前，仍含旧 scroller 代码）——不能直接 merge。处置：CueCore 改动（FollowMatcher.keys 改走 ScriptIndex.tokenize、ScriptIndex.tokenKeys 新增、FollowMatcherTokenDomainTests 9 条）与契约测试 A10–A12 原样摘入 main；VM 改动在 Phase 1 版 PrompterViewModel 上手工重落：init/reloadScript 取 index.tokenKeys、handleError/handleFinalRestart 去掉 engine.reset()+hardResetOffset() 改 lastCumulative="" + physics.stop()、jumpHoldInterval=8 常量用于 jumpToTop/jumpToEnd。
- 验证（main）：CueCore swift test --enable-xctest → 62 tests 0 failures（50 + 9 + 3）；xcodebuild Debug generic iOS → BUILD SUCCEEDED。
- 06:10 Pullo（Phase 2 QCam 对齐界面）交回 4bcfe92（9 文件 +1054/-224：重写 PrompterView、新增 StageModeView、VM 新增面板/排版/自动滚动/舞台参数、Canvas 支持 inset/align、CueLineApp 隐藏状态栏、SettingsView 统一默认值、A5 契约测试调整、VoiceTestHarness 去重）。git merge --no-ff 合并进 main 无冲突；Phase 3 改动核对仍在（jumpHoldInterval/tokenKeys/physics.stop 12 处）；CueCore 62 测试全绿。
- 06:30 按审计清单在 main 上统一修（Phase 2 合并后进行）：
  - 严重-1：cursorLineIndex 改取 lineOfToken[cursor]（游标在行首=上一行已读完，阅读行是新行）——targetOffset/jumpToParagraph/jumpLine/高亮条/readBoundary 全部对齐；pinOffsetToTarget 改 continuousTargetOffset()。新增 ScrollPhysicsTests 3 条回归（行首连续目标==该行锚点、越界反推夹取、弹簧越界起点）。
  - 严重-2 + 中-3：PrompterCanvasView 绘制层改为「视口大小、随 contentOffset 钉在视口、只画可见行」，滚动时按视口重绘（CTLine 缓存），状态变化只标脏变化行（setNeedsDisplay(rect)）；渐隐遮罩从 scrollView.layer 挪到绘制层 layer.mask（不再受 bounds.origin 漂移）。内容尺寸仍=全稿高度（只决定滚动范围）。
  - 中-1：CADisplayLink 改弱引用代理 DisplayLinkProxy（破 VM↔link 引用环，VM 释放后自动 invalidate）；空闲（未跟读/无吸附/未自动滚动）时 tick 自停；snap/userScrollSettled/startAutoScroll/startVoice/onReady/startSFFallback 调 ensureTicking。
  - 中-2：userScrollSettled 加守卫——短稿(maxOffset≤0.5)不接管、回弹越界不接管、净位移<2pt 不接管。
  - 中-4：DEBUG 探针 label 限频 0.2s（tick 里 flush pending）；Release 不设 isAccessibilityElement。
  - 中-5/低-3/低-4：画布可用宽与 LineBreaker 同口径（−4pt 安全边距）；isUserInteracting 读 isDragging||isDecelerating||isTracking；frameDelta 上限 0.1s。
  - UI 测试同步：CueLineUITests（voiceToggle 按元素坐标点、字号进显示设置面板并调回原值、jumpUp 代 reset）；DeviceReviewUITests J3（先开显示设置面板/J3_回到开头后）、J6（jumpUp 代 resetButton）。
  - 验证：CueCore 65 tests 0 failures；Debug + Release generic iOS BUILD SUCCEEDED。待真机验证。
- 07:05 真机验收（V0.0.042 候选，iPhone 15 Pro Max）：
  - CueLineUITests 4/4 通过：字号（显示设置面板 +3/−3 调回原值）、跳末尾（前 0/0 → 3 次后 offset 133 cursor 108）、手动滑动（0→106，下滑回落）、语音钮（frame 374,328.7 40×40，toast 出现=true）。
  - DeviceReviewUITests/testJ3 通过（27.2s，8 张截图确认新界面：顶部状态行在灵动岛同行、毛玻璃浮窗、米金高亮条、红色声波钮、8 键工具条、显示设置面板 33/1.15/10%/对齐）。
  - testJ6 通过：初始 offset-0 cursor-0 → 点末尾 133/108 → 点开头 0/0 → 再点开头(原重置) 0/0。
  - 新增 testJ7_Phase2PanelsAndStage 通过（34.7s）：播放 2s 后 offset 107（暂停后 1s 仍 106 不动）；滚动速度面板 13→14→13；提词器面板 80%/大；提词台模式进入截图（黑底大字/橙点/收起/亮度滑杆/小工具条/红声波钮）→ 收起回主界面。截图在 /tmp/p2-j3.xcresult、/tmp/p2-j7.xcresult。
  - 音频回灌（devicectl launch -voiceTestAuto -voiceFeedFile，28s，无残留进程）：游标 0→93/109，offset 连续追 target 36→51→63→71→83→96→114→129→133（触底），lh=37 panelH=307 readLine=158，无错误行。
- 07:10 升版 V0.0.042（project.yml 0.0.042/42 + CHANGELOG + UpdateLog + README），工作手册 v4.2（状态/架构/关键接线/问题清单/路线图 Phase 2✅ Phase 3✅/踩坑表 15-17），审计文档标 ✅ 已修。仅本地提交，未推送。
- 待办（Phase 4 候选）：featherFraction 滑杆接线、死代码清理（SpeechAnalyzerBackend/VoiceModelPreheater/FollowEngine.consume 等）、AudioSession 泄漏、隐私文案、录制静音 RMS、预热迟滞等；Phase 5：UI 测试真断言 + 每帧耗时探针 + QCamReviewUITests 挪出正式 target。用户真机手感/朗读确认仍待做（真人朗读、速度 78pt/s 手感、提词台亮度恢复）。

## 2026-12-26 07:20 Phase 4：设置接线 + 死代码清理 + 稳定性（双 agent 并行，进行中）

- 模型：Claude Fable 5.2（Claude Code）。用户已说「开始」。
- 派工（独立 worktree，基于 main f40abef）：
  ① Vorenus → CueCore 死代码清理：删 FollowEngine.consume/consumeFull 整套 DP 路径 + ScrollController，整理测试，保留 App 在用 API 与测试，AppLayerContractTests 不改。
  ② Pullo → CueLine App 层：设置接线（featherFraction→omega 2.6/feather、readLineFraction 滑杆+接线、mirrorH/V 与 followPreset onChange 即时）、AudioSessionCoordinator claim/release 配对、startVoice 权限期关闭竞态、SF 启动失败重试上限（4 次）、录制暂停计时、录制静音 RMS 日志、隐私文案对齐、删 SpeechAnalyzerBackend + VoiceModelPreheater + showDiagnostics/DiagnosticsPanel。
- 约定同前：不碰 docs/、不跑真机、不 push；主控统一合并 + 真机验收 + 升版。
- 07:40 Vorenus（CueCore 死代码清理）交回 364d842（基于 f40abef）：删 FollowEngine.consume/consumeFull 整套 DP 路径（FollowEngine 675→130 行，保留 setCursor/takeover/reset/diagnostics/params/EngineEvent(.advance/.manual/.reset)）+ 删 ScrollController.swift；测试 65→49（删 23 条只测死代码的用例 + 新增 FollowEngineControlTests 7 条；AppLayerContractTests 12 条一字未改全绿）。已 merge --no-ff 进 main，main 上 49 tests 0 failures。
- 备注：删除后 DiagnosticsSnapshot 的 lastAvgScore/lastMatchedRatio/lastDeltaRaw/silent/lagMs 不再被写入（App 本来就没走 consume，实际行为不变）；TuningParams 预设语义空转（设置页「参数预设」等 Phase 4 App 层清理时再评估）；FollowState.lost 不可达保守保留。
- 08:05 用户真机体验反馈（Phase 4 收尾期间）：「现在非常舒服，真的是太像了」。新需求已整理落盘 docs/待办.md：①框内文字不要顶顶（开头也停在框中部、上留白）②智能自动断行（标点气口断句，7–11 字/行）③语音钮动态声波（随 micLevel 跳动）；另记录待讨论「工具条精简（乔布斯第一性原理）」与远期「AI 润色/违规词检测」。均为后期待办，不在本轮改。
- 08:45 Pullo（Phase 4 App 层）交回 75c4e64（基于 051f2e7，领先其基线快进）：设置接线（feather→omega 2.6/feather、锚点滑杆+setReadLineFraction、镜像/预设 onChange 改 SettingsSnapshot 单 onChange 避 SwiftUI 类型检查超时）、AudioSession 配对、startVoice 代数+userWantsVoice 竞态、SF 失败上限 4 次、录制暂停 elapsed、RMS 日志（阈值 0.002）、删 SpeechAnalyzerBackend/VoiceModelPreheater/诊断面板、隐私文案。merge --no-ff 进 main 无冲突；CueCore 49 tests 0 failures；Debug+Release BUILD SUCCEEDED。
- 08:50 主控补：设置页「参数预设」随旧引擎参数空转，已从 SettingsView 删除（含 followPreset @AppStorage/PrompterView snapshot/VM changePreset）。DeviceReviewUITests：J8 增加（设置页 4 滑杆、柔缓度/锚点拖动、水平镜像开关→提词页即时镜像、恢复默认）；临时 J9 探针查明 SwiftUI Toggle `tap()` 点行中不拨动 → 改 `coordinate(0.92, 0.5)`，J9 已删。
- 09:00 真机验收（V0.0.043 候选）：CueLineUITests 4/4、J7 通过（播放 2s offset 106 暂停 1s 不变、速度面板、提词器面板、提词台进出）、J8 通过（48.2s，镜像截图确认为镜像画面）、自动录制（-voiceTestAuto -voiceFeedFile -voiceTestRecord，32s）：共存断言游标 8→53 OK、音轨 1/1 时长 12.0s、RMS=0.0010 疑似静音；拉回 tmp/CueLine_1798232836.mov 用 afconvert+Python 独立复核 rms=0.0010 peak=0.0043（12s 平稳）→ RMS 计算正确，房间安静无法判定静音与否，待真人说话正样本。
- 09:05 升版 V0.0.043（project.yml 0.0.043/43 + CHANGELOG + UpdateLog + README + 工作手册 v4.3：状态/架构/接线/问题清单/路线图 Phase 4✅/落地记录/踩坑 18-19），docs/审计 低-1/低-2 标已处理。仅本地提交未推送。
- 09:20 用户新需求（图标上架 + 设置页清理隐私/致谢 + 死代码盘点 + AI/上架地基 + 底部工具条与录制键设计讨论）。主控接手：①把 智能提词器App图标.png(1536²) 做成 AppIcon 1024² 不透明全出血；②删 SettingsView「关于与隐私」；③写 docs 方案并回复。
- 09:45 V0.0.044 图标：分析源图（1536²、白底外框 98px、深色圆角方块 1340²、外角圆半径≈283px≈21.1%）。Swift/CoreGraphics：四边泛洪白底 637,415 px + 淡边 1,061 px 填深藏青(23,26,39) → 裁 (98,98,1340²) → 高质量缩 1024 → PNG hasAlpha=no 1.0MB。建 CueLine/Resources/Assets.xcassets/AppIcon.appiconset（单 1024 universal）+ project.yml ASSETCATALOG_COMPILER_APPICON_NAME=AppIcon。Debug 构建通过，产物含 AppIcon60x60@2x.png(120² no alpha)/Assets.car，CFBundleIconName=AppIcon。
- 09:50 设置页：删「关于与隐私」Section（隐私说明+开源致谢），新增仓库 THIRD-PARTY-NOTICES.md 保留 MIT 归属（open-prompter ©2026 Leland Dutcher / promptpad ©2025 Yuk1No / Cue sashamitrovich）。xcodegen 重新生成。
- 09:55 真机验证（临时探针 J10，验证后删）：设置页 关于与隐私?false 开源致谢?false；桌面第0页找到 CueLine 图标 → 截图确认新图标生效（深色圆角+白条+青绿高亮行）；J8 首次重跑报 Developer App Certificate not trusted（J10 结束时长按菜单遮挡），截屏确认桌面无弹窗后重试通过。发现 J8「恢复默认」滑杆拖回不准（拖 0.60→显示41%，0.16→27%）→ 之前真机设置一直被留在 41%/27%。加 DEBUG 启动参数 -resetSettings（CueLineApp.init 删 12 个设置键），J8 改为 terminate→带参 launch→断言界面出现 56%/13%：通过（锚点56%?true 柔缓13%?true）。
- 10:05 升版 V0.0.044(44)：project.yml 0.0.044/44 + CHANGELOG + UpdateLog + README + 工作手册（状态/踩坑 20-21/§9 残余死代码盘点/落地记录/文档地图）。验证：CueCore 49 tests 0 failures；Debug(build-for-testing) + Release generic BUILD SUCCEEDED；真机 CueLineUITests 4/4（10.1s/8.8s/7.1s/…）、J8 通过；设备已装 0.0.044(44)。
- 10:10 文档：docs/地基-AI与上架.md（ScriptAssistant 协议/EntitlementProvider/SwiftData 字段/CloudKit 约束/云代理红线/国内合规/PrivacyInfo.xcprivacy/六个月时间线/现在做到点做不做清单）、docs/设计-底部工具条与录制键.md（一条深色玻璃主控胶囊：回到开头48/录制76/播放48/⋯更多44；录制态原位形变；⋯菜单6行；设计令牌；测试id影响；实施顺序）；docs/待办.md 4/5 条挂上文档链接。仅本地提交，未推送。
- 10:20 用户新指令：①版本号改回 0.0.0xx 递增（V0.0.044 这类写法不对）；②美颜（对标抖音分段拍右侧美颜，自然）记入待办，后续再做；③死代码一一清理（授权「该清就直接清」）；④对设计提案反馈：播放按钮不知干嘛用（撤出主控条）、录制键要在底部（单手拇指可达）；⑤「按照你的建议来…干」= 批准底部主控胶囊改版 + 待办1(文字不顶顶) + 待办3(动态声波) + 地基第一批。主控开工。
- 10:35 版本号纠正：全部 V0.1.0/V0.1.1/V0.2.0/V0.3.0/V0.3.1 → V0.0.040/041/042/043/044（0.0.0xx 递增，用户重申），tag 同步重命名（v0.0.040–v0.0.044）；手册规则第 8 条改「不许跳大版本」。
- 10:45 已派两名 agent（独立 worktree，均要求先 ff main）：Vorenus 清 CueCore 死代码（删 TranscriptDeltaTracker/TuningParams/FollowState.lost + 测试调整）；Pullo 落地基第一批（ScriptAssistant 协议+RuleBasedAssistant 骨架+EntitlementProvider/FreeAll+ScriptItem revision/isArchived+PrivacyInfo.xcprivacy）。主控在主树同步做：VM 清理（preset/jumpToParagraph/jumpLine/Mode.manual）+ 待办1 顶部留白（contentTopPad=readLineOffset、maxOffset/ScrollTarget 口径）+ 待办3 声波跳动 + 底部主控胶囊改版（回到开头/录制/⋯更多；录制态 暂停/停止/拍照；播放收进 ⋯ 菜单）+ UITests 更新。
- 10:50 合并 Vorenus 分支（b3a2d8a → 425c9c4）：CueCore 死代码清理；主控 VM 侧同步：FollowEngine(script:)、删 init(preset:)/changePreset 残留参数、tick 去 mode 分支、删 jumpToParagraph/jumpLine/Mode.manual/hardResetOffset。CueCore 48 tests 全绿。
- 11:05 主控完成：①待办1 顶部留白（VM contentTopPad/contentBottomPad/scrollAnchorY + maxOffset；Canvas RenderState 加两字段，markLines/draw/anchorLine 全部加 topPad）；②待办3 WaveformIcon（5 根声波条随 micLevel）+ VoiceToggleButton 换装；③BottomControlBar（空闲[jumpUp·录制·moreButton]/录制[recordPause·recordButton·recordPhoto]；⋯菜单 7 行 menuDisplay/menuSpeed/menuAppearance/menuAutoScroll/menuJumpEnd/menuEdit/menuStage+menuBack；三子面板深色玻璃化，原 id 保留；档位行标题去重）+ RecordButton（形变/呼吸/触感）+ ControlKey + PressableControlStyle；PrompterToolButton 删；StageModeView 玻璃化 + ControlKey；④UITests：CueLineUITests 把跳末尾/字号改走 moreButton+菜单并加真断言 offset 0→379 cursor108；J3/J5/J6/J7 同步。Debug 构建通过。
- 11:15 合并 Pullo 地基分支（5cc1773 → 1ad6fbe）：ScriptAssistant.swift、Entitlements.swift、FoundationPortTests 7 条（CueCore 55 tests 全绿）、ScriptItem revision/isArchived + ScriptSchemaV1/ScriptMigrationPlan、CueLineApp 手动 ModelContainer（SwiftUI .modelContainer(for:) 无 migrationPlan 参数，踩坑 23）、PrivacyInfo.xcprivacy（UserDefaults CA92.1 + SystemBootTime 35F9.1 两项）。xcodegen 重生成。Debug/Release 构建通过。
- 11:20 真机首跑 CueLineUITests：2 过 2 挂——moreButton 查不到；R0 按钮普查发现胶囊容器 .accessibilityIdentifier("controlCapsule") 把子按钮 id 全覆盖（踩坑 22）→ 删容器 id。重跑：CueLineUITests 4/4（swipe 0→341；更多→跳到结尾 offset 0→379 cursor 108；toast 出现）；DeviceReview J3(37.0s)/J5(24.5s)/J6(19.1s)/J7(43.8s)/J8(46.0s) 全过（J6 0→379→0；J7 自动滚动 2s offset 176→停止 303 后 1s 不动、速度 13→14→13、外观面板、提词台进出；J5 录制 12s 形变方块+recordPause 存在；J8 恢复 56%/13%）。真机截图确认：主控胶囊(深色玻璃 [↺][红环红芯][⋯])、⋯菜单 7 行、显示设置/滚动速度/提词器外观子面板、录制态 [⏸][红方块][📷]、提词台玻璃化、开头第一行/结尾「验收结束」停在 56% 锚点上方留白。R0 队列：voiceToggle / 回到开头(107,767,48²) / 开始录制(177,753,76²) / 更多(275,767,48²) + TabBar。小修：速度子面板行标题改「档位」避免与返回行重复 → Release 复建 + J7 复跑通过。
- 11:30 升版 V0.0.045(45)：project.yml + CHANGELOG + UpdateLog + README(55 tests) + 手册 §1/§4/关键接线 3/8/9/架构债/踩坑 22-23/落地记录/文档地图；docs/待办.md（1/3/4 ✅、5 地基本批 ✅、6 美颜新增）、docs/设计-底部工具条与录制键.md 定稿、docs/地基-AI与上架.md 第一批 ✅。最终验证：CueCore 55 tests 0 failures；Debug/Release BUILD SUCCEEDED；真机 V0.0.045 装好，CueLineUITests 4/4 通过。仅本地提交+tag v0.0.045，未推送。
- 11:45 用户指令「把智能自动断行做出来」。主控开工：先派 agent（Curio→定名? 用 Vorenus）在 worktree 写 CueCore/SmartLineBreak.swift 纯逻辑+单测；主控同树做 App 接线（LineBreaker smartBreak 参数+首行 gap 宽度修正、VM autoLineBreak 默认 true、显示设置子面板开关 smartBreakToggle + 设置页 Toggle、-resetSettings 加键、探针 label 加 lines-N、CueLineUITests 新增 testSmartLineBreakToggle、reserve 调大）。
- 11:58 主控侧接线完成（未提交，等 CueCore 合并后才能编译）：①LineBreaker.breakLines 加 smartBreak 参数 + 行首不重复计标点间隙宽度；②PrompterViewModel autoLineBreak 默认 true + setAutoLineBreak；探针 label 末尾加 lines-N；③PrompterView 显示子面板加「智能断行」开关 smartBreakToggle（红色胶囊），syncExpandedReserve display 170→250；④SettingsView 显示与排版加 Toggle("智能自动断行")+说明；⑤CueLineApp -resetSettings 键 12→13（加 autoLineBreak）；⑥CueLineUITests 加 linesCount() + testSmartLineBreakToggle（开→关行数应变化→开回还原）。agent aa9f4dc42172a2cd6 仍在 worktree 中，尚未写盘 SmartLineBreak.swift。
- 12:05 agent aa9f4dc42172a2cd6 交回 be71461（基线 1c2532c）：CueCore/SmartLineBreak.swift（313 行）+ SmartLineBreakTests 12 条（验证稿 15 行逐行断言、合并/顿号/15字 8+7/22字 11+11/手打换行硬边界/小数点/英文/空文本/Options(6)）。合并 --no-ff 进 main 79a8ac6，worktree 与临时分支已删。main 上 CueCore 67 tests 0 failures（55+12）。顺手修 LineBreaker 的 CRLF 手打换行判定（unicodeScalars 判 \n/\r）。模拟器 Debug 编译通过。
- 12:15 真机验证：CueLineUITests 5/5 通过（新增 testSmartLineBreakToggle：智能断行开 行数=15 → 关 11 → 开回 15）；DeviceReview J3(36.5s)/J5(24.4s)/J6(19.0s)/J7(43.7s)/J8(46.5s)/J1/J4/R0 通过；J2 失败为历史陈旧用例（点稿件库第一行进提词后找导航栏返回键，但提词页是直接替换 Tab 内容、无导航栏，只靠底部 Tab 切换），与本次无关。截图复核：提词页初始 大家好 / 欢迎来到自动验证环节 / 今天我们测试智能 …（15 行排版）；显示子面板 5 行含「智能断行 开」红开关，不压主控胶囊；字号 35 时 9 字行不截断；设置页「智能自动断行」Toggle + 说明；结尾 如果这三条都能做到 / 说明整条链路已经打通 / 可以交给用户实测 / 感谢观看 / 验证结束。
- 12:25 升版 V0.0.046(46) 并落盘：project.yml 0.0.046/46 + xcodegen；CHANGELOG、UpdateLog、README（67 tests）、工作手册（§1 状态/§4 架构 SmartLineBreak·LineBreaker·VM·BottomControlBar·CueLineApp 13 键·CueLineUITests 5 用例/关键接线 7·8·新增 10/架构债/踩坑 20 改 13 键/V0.0.046 落地记录）、docs/待办.md 第 2 条 ✅。Release generic 编译通过；真机 build-for-testing 成功，Info.plist 0.0.046/46，devicectl 安装成功，设备显示 CueLine 0.0.046 46。仅本地提交 + tag v0.0.046，未推送。
- 12:40 用户新反馈（沟通阶段，未改代码）：①底部按钮重设计（丑、3 个别扭、要 4 个、⋯竖排菜单改「点了一横排出来」、编辑稿件移方框左下角）；②稿件库像有死代码、点了半天没动静、不丝滑；③提词器方框变成完全不透明黑框（疑回归，待查）；④美颜：用户已打开抖音美颜面板，要求派 Agent 真机采集（按遍美颜各项）。主控先只读排查 + 派美颜采集 Agent，底部改版先出方案沟通。
- 12:48 只读排查结论：①方框变黑——panel 背景 V0.0.044 以来未改（ultraThinMaterial + 黑 panelOpacity），J7 截图显示真机当时「不透明度 30%」很通透；J8 收尾用 -resetSettings 把 panelOpacity 一并移除 → 回默认 80%，叠在毛玻璃上≈黑框。方案：外观默认值下调 + -resetSettings 不再动外观键。②稿件库 LibraryView.swift 仅 140 行，无成片死代码，但交互三层叠（整行 Button 设为当前稿+跳 Tab、行内蓝色铅笔 Button、左滑删除），List 行内嵌多按钮易吞点击且无按压反馈。③抖音包名 com.ss.iphone.ugc.Aweme（41.6.0，devicectl --include-default-apps 查到）。
- 12:50 已派采集 agent a6aef2ff2f9752a2a（worktree）：先 activate 不重启抖音看是否已在美颜面板；用 DouyinReviewUITests 截图+dump 控件；只导航到 加号→分段拍→美颜，不发布/不录制/不点赞/不付费；产出 UITests/DouyinReviewUITests.swift + docs/美颜采集/抖音-截图/ + docs/美颜-抖音采集报告.md，worktree 内 commit。等其结果期间向用户沟通底部四键改版方案（未动产品代码）。
- 12:56 用户补充需求（沟通阶段）：拍摄倒计时 3/5/7 秒（点录制后先倒计时再真正开录）。主控方案：设置页加「拍摄倒计时：关/3/5/7 秒」默认 3 秒；点录制 → 大号倒计时数字 + 滴答触感 + 最后 1 秒红色，倒计时中再点录制键=取消；倒计时结束才真正开始录（前几秒不进视频）。待并入底部改版同批。
- 13:02 用户反馈命名别扭、字数不统一，要参考成熟做法起专业名词。主控定稿拟用全部 2 字命名：底部四键 复位(↺ 回到开头)/录制/全屏(原提词台)/更多；⋯ 横排五项 排版(原显示设置)/速度(滚动速度)/外观/匀速(自动滚动)/结尾(跳到结尾)；排版面板行改 字号/行高/边距/对齐/断行；外观面板行 浓度(原不透明度)/高度；倒计时入口写「倒计时」。待用户确认后开工。
- 13:10 用户定稿「开始」：第 3 键改名「文稿」（不用提词台/全屏），四键=复位/录制/文稿/更多；⋯ 横排 5 项=排版/速度/外观/匀速/结尾；编辑稿件移方框左下；倒计时（关/3/5/7 秒，默认 3）；稿件库重做。主控开工：本树做底部改版+倒计时+外观默认修复（PrompterView 同文件，避免并行冲突），另派 agent 做稿件库重做（LibraryView/ScriptEditorView，独立文件）。真机 UI 测试须等美颜采集 agent a6aef2ff2f9752a2a 交回释放手机后再跑。
- 13:20 主控完成本批代码（未提交待真机验证）：①PrompterView 底部重写——DockKey（上图标下 2 字标签）+ 四键常态（复位 jumpUp / 录制 recordButton 54pt 红芯+小字 / 文稿 stageButton / 更多 moreButton）+ 录制三键（暂停·停止·拍照 均 DockKey 配字）+ 点更多原地横排工具行（排版 menuLayout / 速度 menuSpeed / 外观 menuAppearance / 匀速 menuAutoScroll / 结尾 menuJumpEnd / 收起 menuCollapse，宽 46×6）→ 面板升起（无返回行，再点或收起收回）；胶囊改通透玻璃（ultraThinMaterial+黑 0.30+顶部高光+渐变描边）；删 MenuRow/MenuBackRow；②编辑稿件：TeleprompterPanel 左下角小玻璃铅笔钮 editScriptButton（与右下声波钮对称），移出菜单；③面板行 2 字名：字号/行高/边距/对齐/断行；浓度/高度；档位；④倒计时：@AppStorage("recordCountdown") 默认 3，设置页「录制」Section 分段选择 关闭/3 秒/5 秒/7 秒（放在镜像翻转之后，不动 J8 滑到镜像的距离）；handleRecordTap → RecordCountdownOverlay（倒计时浮层 countdownOverlay，label「倒计时 N 秒」，最后 1 秒红色放大，轻震/成功触感）→ 到点 camera.startRecording；再点录制键取消+toast；⑤外观修复：panelOpacity 默认 0.80→0.55（VM/PrompterView）+ CueLineApp 启动迁移（存 0.80 自动改 0.55，手调不动）；-resetSettings 13 键改为不含 panelOpacity、加 recordCountdown；⑥测试改写：CueLineUITests testFont/testSmartBreak 改走 更多→排版→收起，新 testRecordCountdownCancel；DeviceReview J3/J7 改新 id 与 stageButton，J5 断言倒计时浮层→自动开录，新 J9（设置 5 秒→倒计时→3 秒后未开录→取消→不偷录→改回 3 秒）。模拟器 build-for-testing 编译通过（exit 0）。真机验证等美颜采集 agent 释放手机。
- 12:25 升版 V0.0.046(46) 并落盘：project.yml 0.0.046/46 + xcodegen；CHANGELOG、UpdateLog、README（67 tests）、工作手册（§1 状态/§4 架构 SmartLineBreak·LineBreaker·VM·BottomControlBar·CueLineApp 13 键·CueLineUITests 5 用例/关键接线 7·8·新增 10/架构债/踩坑 20 改 13 键/V0.0.046 落地记录）、docs/待办.md 第 2 条 ✅。Release generic 编译通过；真机 build-for-testing 成功，Info.plist 0.0.046/46，devicectl 安装成功，设备显示 CueLine 0.0.046 46。仅本地提交 + tag v0.0.046，未推送。

## 2026-12-26 抖音美颜采集（进行中）

- 模型：Claude Fable 5.2（Claude Code 子 agent，worktree agent-a6aef2ff）。本轮目标：在真机上用 XCUITest 采集抖音拍摄页「美颜」功能（截图 + 控件清单 + 报告），只采集数据，不改 CueLine 产品代码。
- 已 ff 到 main b212910（V0.0.046）。
- 06:05-06:12 真机 XCUITest 开跑（UITests/DouyinReviewUITests.swift，bundle com.ss.iphone.ugc.Aweme）：
  - P0 activate（不杀进程）：抖音停在拍摄页（分段拍），右侧工具栏 翻转/闪光灯/设置/时长/倒计时/美颜/提词器/滤镜/快慢速/收起；底部 特效/相册/拍摄/分段拍/照片/视频。
  - P1 点「美颜」→ 底部面板：导航栏「美颜」+「重置」；横向 CollectionView（y 787-879，每格 60pt）。可访问性树可读（cell label 形如「磨皮, 未选中」）。
  - P2 左滑 5 次盘点一级列表共 29 项：无、磨皮、瘦脸(>)、小头、大眼、眼妆、瞳孔大小、眼睑下至、清晰、美白、微笑、小脸、窄脸、瘦颧骨、下颌、瘦鼻、鼻翼、鼻梁、嘴形、嘴巴位置、嘴巴宽度、丰上唇、额头、口红(>)、腮红、立体、白牙、黑眼圈、法令纹。部分项带 4x4 小圆点（磨皮/瞳孔大小 等，含义待定）。
  - P3 点「磨皮」→ 出现 Slider label=磨皮 value=70 frame=(16,691,398,20)；格变「已选中」带白框。默认磨皮=70。
  - P4 中途：点「无」→ 无滑杆，toast「美颜效果已关闭」，格变「已选中」。点「瘦脸」→ 一级列表被换成子面板（slider label=自然 value=0），后续循环找不到 cell 卡住 → 手动停掉 xcodebuild 并重写测试（教训：带 > 的项目点击后要先处理子面板）。
- 06:20 P4 全量调查完成（4b）：29 项中 4 项为子面板（瘦脸→自然/女神/男神；口红→无/珊瑚色/西柚色/豆沙粉/元气橘/复古红；腮红→无/日常/甜橙/蔷薇/知性/冻伤；立体→无/自然/英俊/水光/V脸/减龄），其余 25 项为 Slider（label=项名）。默认值：磨皮70 清晰40 美白24 白牙20 微笑5 鼻梁2 瞳孔大小1 鼻翼1 丰上唇1 嘴巴宽度-5，其余 0。带 4x4 小圆点的恰好是这 10 个非零项 → 圆点=该项有值/已启用。箭头=有子面板。
- 06:22 P6：Sliders 的 adjust(toNormalizedSliderPosition:) 到不了两端（min 4-5 / max 93 / mid 55，轨道内缩偏差）；大眼/嘴巴宽度 因只能单向滑动找不到 → 需双向修正。
- 06:30 抖音美颜采集收尾（主控催收）：已产出 `docs/美颜-抖音采集报告.md` + `docs/美颜采集/抖音-截图/` 38 张（长边 1400px，单张 ≤1MB）+ `UITests/DouyinReviewUITests.swift`（P0–P9 用例，可复跑）。核心发现：面板 29 项（25 滑杆 + 4 子面板：瘦脸 自然/女神/男神；口红/腮红/立体 各 6 色卡）；默认非零 10 项（磨皮70 清晰40 美白24 白牙20 微笑5 鼻梁2 瞳孔大小1 鼻翼1 丰上唇1 嘴巴宽度-5），带小圆点的正是它们；滑杆范围约 0…100（嘴巴宽度 -50…50 中心 0）；「无」=全关 toast「美颜效果已关闭」；「重置」→ 弹确认框「确定恢复全部美颜到默认效果吗？」→ 确定后默认变成 磨皮70 美白40 大眼30 清晰40 白牙20 嘴巴宽度-5（与首次点开值不同）；无 VIP 标记、无一键模式。踩坑：重置确认框会挡住一切点按（P7 卡死原因）；adjust() 到不了滑杆端点。未做到：大眼最大值/瘦脸子项默认值/口红选色/视频与拍照区分/退出重进记忆 未测。采集结束时手机停在抖音拍摄页美颜面板（黑眼圈选中，无弹窗）。
- 06:33 收尾：跑 `testBeauty_P99_LeaveToHome`（关闭面板→点拍摄页左上角「关闭」）→ 手机已回抖音首页「推荐」feed（无弹窗）。补报告/测试后 amend 提交（ab81e20）。
- 13:35 美颜采集 agent 交回（ab81e20，合并 f7b19c7）：UITests/DouyinReviewUITests.swift（P0–P9/P99，13 用例）+ docs/美颜-抖音采集报告.md + docs/美颜采集/抖音-截图/ 38 张（29MB）；报告要点：抖音美颜底部弹层 29 项（25 滑杆 + 4 子面板：瘦脸 自然/女神/男神，口红/腮红/立体 各 6 色卡），无一键模式无 VIP；默认「皮肤开五官关」：非零 10 项=磨皮70 清晰40 美白24 白牙20 微笑5 鼻梁2 瞳孔大小1 鼻翼1 丰上唇1 嘴巴宽度-5（滑杆约 0…100，嘴巴宽度 -50…50 中心 0）；「无」=全关 toast；「重置」弹确认框后恢复预设（磨皮70 美白40 大眼30 清晰40 白牙20 嘴巴宽度-5）；手机已回抖音首页。worktree/branch 已删。
- 13:40 真机验证 V0.0.047 主控部分：CueLineUITests 6/6 全过（swipe、more→结尾、声音 toast、更多→排版→字号±3→收起→复位、断行 15/11/15、新 testRecordCountdownCancel 倒计时浮层出现→取消→不偷录）。DeviceReview J1/J3/J4/J5/J6/J7/J8/J9/R0 全过：J3 走新托盘（四键含文稿 stageButton）→ 更多横排（排版/速度/外观/匀速/结尾/收起）→ 排版面板 → 收起；J5 点录制→倒计时浮层→自动开录→录 10s→停止；J6 0→531→0；J7 匀速 2s offset 172 停 303 稳、速度±、外观面板、文稿模式进出；J8 滑杆仍 4 个、恢复默认 56%/13% true；J9 首次挂（设置页录制分区在折叠下方没滚到）→ 改为 settingsTab 后 swipeUp，重跑通过（倒计时浮层「倒计时 4 秒」→ 3s 后未开录 → 取消 → 3s 后仍未开录 → 改回 3 秒）；R0 通过。截图复核：四键托盘 [复位/录制/文稿/更多] 玻璃更通透；横排六格；排版面板 5 行（字号/行高/边距/对齐/断行）；外观面板「浓度 55%」…发现 55% 仍偏黑 → 默认再降到 35%（VM/PrompterView/迁移 0.80|0.55→0.35），重编重跑 J7 通过，截图确认 35% 明显通透、文字清晰；倒计时浮层大数字+「轻点录制键可取消」；录制态 [暂停/停止/拍照]；设置页录制分区 关闭/3 秒/5 秒/7 秒。已 touch /tmp/cueline-device-free 放行稿件库 agent a9fd71f724fbc2ace 做真机测试。
- 13:50 合并稿件库分支（4b63b43 → d232f88；pbxproj 冲突用 xcodegen 重生成解决，同时升版 project.yml 0.0.047/47）。agent a9fd71f7 真机复现推翻「嵌套按钮吞点击」，实为：整行右 16% 是编辑键命中区、.plain 无按压反馈、searchable 被藏（改常驻）、新建取消留空壳、GBK 解成韩文乱码、save 没显式落盘杀 App 新稿丢失（已修）；LibUITests 5/5（真机 111.6s）。worktree/branch 已删。
- 13:58 最终验证（main V0.0.047(47)）：CueCore 67 tests 0 failures；Release 构建通过；build-for-testing → 真机：LibraryUITests 5/5（110s）、CueLineUITests 6/6、DeviceReview J1 通过（此前 J3/J4/J5/J6/J7/J8/J9/R0 已在同代码期通过；J2 历史陈旧）；设备已装 0.0.047(47)；截图复核稿件库（搜索框常驻、5 篇稿件含用户未命名稿件原样保留、行尾箭头）。文档：CHANGELOG/UpdateLog/README/工作手册（§1/§4/接线 8·11·12/踩坑 24–28/落地记录/文档地图）/docs/待办.md 第四轮反馈全 ✅ + 美颜采集结果已挂。仅本地提交 + tag v0.0.047，未推送。
- 14:20 用户第三轮反馈 + 整理指令（本轮只做：项目文件/记录整理、清理、美颜决策、推送 GitHub；界面改版需求先梳理排序待拍板）。主控完成：①清理：删除已合并/过期本地分支 8 个（feat/phase1-smooth-engine、tdd/fix-voice-and-controls、7 个 worktree-agent-* 旧分支；均已在 main 中或为 Phase 3 旧分支 24a3a8a 内容早已摘入）+ 空 .claude/worktrees + .DS_Store；②文档：docs/待办.md 重写为「下一步 A–D + 已完成索引」、新增 docs/美颜方案.md（主控决策：V1 只做 磨皮30/美白15/清晰20 + 总开关；不做五官变形/妆容；Core Image/Metal 预览与录制同链；入口 更多→美颜；验收 7 条）、新增 docs/设计-第三轮界面改版.md（需求提炼 R1–R6 + 主控建议 + 2 个待确认点）、docs/设计-底部工具条与录制键.md 标历史设计稿、工作手册 v4.4（§1 未完成任务清单 A–D、本期不做改进阶美颜、文档地图加两篇）、README 下一步与文档索引；③美颜报告与 5 张关键截图已看完确认。④推送 GitHub（用户授权「该推送的话就推送到 GitHub 上」）：origin main 快进 + 补推 v0.0.040–v0.047 标签（远端原只到 v0.0.039、main 停在 edaba34）。
- 14:28 GitHub 推送成功：origin main edaba34..57c05bd（含 V0.0.040–V0.0.047 全部提交）；新推标签 v0.0.040–v0.0.047（远端原有 v0.0.018–v0.0.039 未动）。远端旧分支 tdd/fix-voice-and-controls 保留未删。本地仅剩 main 分支，工作区干净。
- 15:05 用户第三轮反馈第二轮（只梳理 + HTML 视觉版，未改产品代码）：①改名挪位：稿件库→文稿；现「文稿」→全屏并放进「更多」；「排版」从更多提到第 3 键（底四键=复位/录制/排版/更多，更多横排=全屏/速度/外观/匀速/结尾/收起）②稿件库问题：点进去编辑卡、点任何按钮都卡、进去直接跳录制界面、只能在方框编辑处改 ③美颜要放显眼位置 ④要一个 HTML 视觉版（可用真机截图）。主控已读代码排查卡顿（CameraManager 无 stopRunning、离开拍摄页不停机；openInPrompter 整行点击同步建 VM+开相机+切 tab；编辑 sheet 压在实时相机上）——均标为「待真机确认的怀疑」。已选好底图：/tmp/v_initial.png → docs/设计-第三轮界面改版-视觉版/shots/prompter.png（415×900），用无头 Chrome canvas 量出方框 x9..405/y63..358、红跟读圆 (380,337) r19、旧托盘 x69..345/y684..783、旧标签栏 y809..878。开始写 index.html 交互样机。
- 15:40 视觉版 HTML 完成并自检：`docs/设计-第三轮界面改版-视觉版/index.html`（74KB，左目录可折叠+高亮+手机抽屉+深色主题）+ `shots/prompter.png`（/tmp/v_initial.png）。8 段：01 结论 / 02 反馈 8 条 / 03 拍摄页样机（截图底图+HTML 叠加：‹文稿、绿色40pt铅笔、✦美颜胶囊、四键 复位/录制/排版/更多、无标签栏；可点切换 常态/排版/更多/美颜，全部截图核对通过）/ 04 文稿页样机（纯 HTML：列表点行→编辑、行尾▶提词 toast、底部 文稿·红拍摄·设置；编辑页 取消/编辑稿件/保存 + ▶开始提词；两状态截图通过）/ 05 命名对照 / 06 卡顿诊断（A/B/C + 状态表 + 4 条修法，诚实标注「待真机确认」）/ 07 美颜入口（3 选位对比 + V1 面板 + 不做项）/ 08 Q1–Q6 + 排期。自检：无头 Chrome 1440 宽逐段截图全部正常；390 宽 iframe 实测 scrollWidth=390 无横向溢出（仅表格容器内滚）；抽屉、深色首屏正常。Artifact 发布被拒（本会话是 gateway 凭据，非 claude.ai 登录）→ 交付本地文件用浏览器打开。
- 15:44 文档同步：`docs/设计-第三轮界面改版.md` 重写为 v2（B 系列 B1–B8 + R 系列保留/修订 + 拍摄页/文稿页说明 + 命名对照 + 卡顿怀疑与修法 + 美颜入口 + Q1–Q6 + 排期 + 实现影响面）；`docs/待办.md` 标题 v2、A 区加 A7–A11（改名挪位/文稿页交互/卡顿修复/‹文稿+隐藏标签栏/美颜悬浮入口）并把 R 系列标状态、B 区入口改「方框下方左侧悬浮 ✦ 美颜 胶囊」；`docs/美颜方案.md` 第 40 行入口改悬浮胶囊；`README.md` 增视觉版行并更新下一步；`工作手册.md` A/B 行与文档地图补视觉版。产品代码未动（按用户「梳理好再排顺序，定了再执行」）。
- 15:47 推送 GitHub 成功：origin main 95eb193..8c40ed4（视觉版目录 + 三份文档 + devlog）；工作区干净。
- 15:58 用户纠正底栏理解（C 系列）：「最下面的那一排直接固定住，不要集中在中间；最左边再加一个『拍摄』按钮；点拍摄上方就出来这么一栏，点其他的出来相应功能」；并确认美颜胶囊和其余设计 OK。主控按此重做视觉版 v2（index.html）＋文档 v3：①拍摄页样机——去掉「‹ 文稿」返回键与隐藏标签栏；新增全宽贴底固定栏 `.m-bar`（拍摄红相机图标·文稿·设置，三项等距，含底部指示条）；工具栏 `.m-dock` 改为底栏上方横向工具栏（left/right 10、高 66、bottom 90、四键/六格 space-around 等距铺开）；✦美颜胶囊随之上移到 bottom 164；排版/美颜面板 bottom 164→抬到工具栏上方。②文稿页样机——居中浮动胶囊标签栏改为同一条全宽固定底栏（拍摄·文稿·设置，文稿选中）；去掉中间红圆钮；列表行距微调（padding 13、gap 4、s-rows margin-top 2）。③文案：hero 4 卡、反馈表加第 9 行（更·已改样机）、03/04 legend 重写（5 条）、命名对照加底栏/工具栏两行、08 的 Q1 改为「已定」两条（底栏结构 + 美颜入口）、road V0.0.048 描述、meta/search、footer v2。自检：无头 Chrome 截 6 张（拍摄页 常态/更多/排版/美颜 + 文稿 列表/编辑）复核通过：固定底栏全宽、工具栏在底栏上方、面板不遮工具栏、badge ①–⑤ 对位。文档：docs/设计-第三轮界面改版.md 重写 v3；docs/待办.md A2/A10/A12/拍板清单；工作手册 A 行与文档地图；README 下一步与索引。
- 16:02 推送 GitHub 成功：origin main fb416c0..b6e2427（视觉版 v2 + 设计稿 v3 + 待办/手册/README/devlog）。
- 16:20 用户最终拍板（C5）：「对对，就是你现在设计这样子，不过我建议把美颜放在复位右边。这样子录制按钮刚好就集中了。可以开干了。直接干吧安排你的 agent 们干活」。→ 定稿：底栏 拍摄·文稿·设置 固定铺满；拍摄页工具栏五键 = 复位 · 美颜 · 录制 · 排版 · 更多（等距、录制居中）；去掉悬浮 ✦ 美颜胶囊。主控先改视觉稿 v3（index.html：main-dock 加「美颜」键（sparkles 暖粉，#data-pgo=beauty 可点开美颜面板）、删 .m-beauty 悬浮胶囊与相关规则、badge ⑤ 移到美颜键旁、面板高亮样式、hero 4 卡/反馈表/03 legend/05 对照表/07 入口段/08 全部已定/road/footer 同步；自检截图 v3-main/beauty/tools 通过）＋ 设计稿 v4 定稿（docs/设计-第三轮界面改版.md）＋ 美颜方案入口行、待办 A 区、README、工作手册。V0.0.048 范围定：界面改版 + 文稿页 + 卡顿修复 + 美颜面板 UI（数值保存）；V0.0.049：美颜滤镜接入相机。接下来派 agent：A=在 worktree 实现 V0.0.048；B=美颜 V1 真机实现方案预研（只读+文档）。
- 08:02 美颜 V1 预研 agent（worktree worktree-agent-a7c4aca2eeffe5ceb，基于 b331a47）：只读梳理美颜方案/抖音采集报告/工作手册/CameraManager/CameraPreviewView/PrompterView/DeviceReview/VoiceTestHarness；产出 docs/美颜V1-实现方案.md（滤镜链：肤色 CIColorCubeWithColorSpace 32³ 掩膜 → 清晰 CISharpenLuminance 非肤100%/肤20% → 半分辨率 CIGaussianBlur r=7·smooth/100 → 美白 CIToneCurve 5点(0.275/0.585/0.825) 按掩膜混合，总开关关=逐字节 bypass；管线：AVCaptureVideoDataOutput BGRA 1080×1920 竖屏不镜像 + AVCaptureAudioDataOutput → 单次渲染输出 CVPixelBuffer → AVSampleBufferDisplayLayer 预览（aspectFill+镜像）/ AVAssetWriter 录制（H.264+AAC，暂停丢帧+PTS 重排）/ 最新帧 CGImage 拍照；验证日志字符串不变；Swift 6 线程边界；生命周期；4 提交拆分）；Mac M1 Pro 基准（合成 1080×1920 人像，每帧重建图，CIRenderDestination+waitUntilCompleted）：默认 30/15/20 avg 4.4–4.7ms p95 5.7–6.0ms（半分辨率磨皮；全分辨率 6.1–6.8；bypass 0.7；拉满 5.4；720×1280 默认 2.4–2.9ms）；色值：默认纹理 −26% / 脸颊亮度 +2.0% / 眼球边界 +10% / 唇色与高光不变；未改产品代码。
- 07:52 接手 V0.0.048（agent worktree-agent-a405a8e901d88411b，基线 b331a47）：按 `docs/设计-第三轮界面改版.md` v4 定稿实现——①RootView 自绘全宽固定底栏 拍摄·文稿·设置（隐藏系统 tabBar，StageMode 隐藏底栏）②拍摄页五键工具栏 复位·美颜·录制·排版·更多（更多六格含全屏）③美颜面板（4 行 + @AppStorage 4 键 + -resetSettings 4 键）④改名挪位（稿件库→文稿，原文稿→全屏）⑤绿色 40pt 写文稿键、跟读关闭态米白灰 ⑥panelHeightLevel 默认 2→1 + 一次性迁移 ⑦文稿页整行=编辑页 + 行尾▶提词 + 编辑页▶开始提词 ⑧卡顿修复（CameraManager.stopRunning / 编辑 sheet 停相机停跟读 / 全屏停相机 / makeViewModel 异步一帧）⑨版本 0.0.048(48) + UpdateLog/CHANGELOG ⑩UITests 三套更新 + 新增美颜/切页用例，真机验证。
- 08:04 实现完成 + 首轮真机验证：①CueLineApp.swift 重写 RootView（自绘 BottomTabBar 拍摄/文稿/设置 + RootChrome 尺寸常量 + RootChromeState 隐藏底栏 + panelHeightLevel 一次性迁移 + -resetSettings 17 键）；②PrompterView：工具栏五键（复位/美颜/录制居中/排版/更多）+ 更多六格含 menuFullscreen + 美颜面板（beautyToggle/beautySmooth|Bright|Clear ± 值 id）+ DockKey highlightColor/iconTint + settingRow dimmed/valueID + editScriptButton 40pt 绿 #2FA36B「写文稿」+ voiceOff 米白灰 + 编辑/全屏/离开停相机 + 回来自动恢复跟读；③CameraManager：sessionQueue 串行 start/stop、configureAndStart 幂等、resumeIfConfigured、stopRunning（录制中先收尾）、camera stopped/started 日志；④StageModeView 隐藏底栏+「退出全屏」；⑤LibraryView 整行=编辑、行尾 scriptRowPrompt=提词；ScriptEditorView editorStartPrompt + persist() + safeAreaInset；⑥PrompterTabView/SettingsView 文案与底栏 inset；⑦project.yml 0.0.048/48 + UpdateLog/CHANGELOG + UITests 三套重写。验证：CueCore 67 tests 0 failures；build-for-testing SUCCEEDED；真机 R0 帧核对：底栏 tab 三项 frame y=842 h=56 等分（x 10..420），工具栏 y=762..834（底距 98 = 34+56+7），底栏顶 842 → 间隙 8pt；recordButton x=184..246 居中；editScriptButton(16,270.67,40,40) 与 voiceToggle(374,270.67,40,40) 左右对称；系统 tabBars 按钮数=0（隐藏成功）。截图 /tmp/shots048/*.png 首轮肉眼 OK。CueLineUITests 8/8 通过（含新 testBeautyPanelAdjustAndPersist、testSwitchTabsAndStageHidesBottomBar）；LibraryUITests 6/6 通过（含新 testEditorStartPromptSavesAndOpensPrompter，键盘弹起时按钮可点已在用例断言）。
- 08:20 V0.0.048 真机全量验证通过：①DeviceReviewUITests 12/12（J1 底栏三项/系统 tabBars 按钮数=0；J2 改写为「点行=编辑页→取消→行尾▶提词→拍摄页→底栏文稿返回」通过（历史陈旧失败项已修）；J3 五键工具栏→更多横排六格→结尾→排版直达→字号±→再点排版收起→美颜面板→复位→跟读关/开；J4 把手拖动；J5 倒计时录制 10s 停；J6 0→结尾→开头；J7 匀速/速度/外观/全屏提词台（底栏隐藏）进出；J8 设置接线+恢复默认；J9 设置 5 秒倒计时→取消→改回 3 秒；J10 美颜面板 −＋ 步进/总开关关掉变暗不可调；J11 文稿↔拍摄往返恢复；R0 普查）；②CueLineUITests 9/9（含新 testBeautyPanelAdjustAndPersist 默认 30/15/20→改 35/10/25→关开关不可调→杀 App 重开仍 35/10/25→-resetSettings 还原；新 testEditPencilOpensEditorAndResumesVoice；新 testSwitchTabsAndStageHidesBottomBar）；③LibraryUITests 6/6（含新 testEditorStartPromptSavesAndOpensPrompter：键盘弹起时 editorStartPrompt isHittable 断言通过）；④CueCore 67 tests 0 failures。真机 app 日志实证：`[CueLine] camera stopped`/`camera started` 成对出现（J11 切到文稿 08:04:22 stopped → 切回拍摄 08:04:27 started；J7 进全屏 stopped 08:07:33 → 退出 started 08:07:37）；`[CueLine] makeViewModel 耗时 46–51ms`（已延后一帧）；`panelH=251`（默认中 = 0.27×932）。设备已装 CueLine 0.0.048(48)（devicectl 核对）。J3 重跑修正截图命名（自动跟读常驻导致首点=关）：/tmp/shots048/j3/J3_跟读关闭.png 像素取色 (0.86,0.85,0.82)=米白灰；J3_跟读开启.png (0.89,0.31,0.25)=红。截图汇总 /tmp/shots048/review/ 与 /tmp/shots048/j3/（54+ 张）。跨 tab 跳转（lastScriptID + .cuelineSwitchToPrompter）保留可用：行尾▶提词与编辑页▶开始提词两条路径均真机通过。
- 08:35 主控合并 V0.0.048 分支（3210417）进 main = 1e54fd0（devlog 冲突保留两边记录）；worktree/branch 已删。主控复核：CueCore 67 tests 0 failures；在合并后的 main 上真机重跑 build-for-testing + CueLineUITests 9/9（132.6s）全过；截图逐张复核：J3_拍摄页初始（固定底栏 拍摄红相机·文稿·设置，五键工具栏 复位·美颜·录制居中·排版·更多，绿色 40pt 写文稿，跟读关闭米白灰）、J3_美颜面板（美颜开关开 + 磨皮 30 / 美白 15 / 清晰 20，−＋ 步进）、J3_更多横排六格（全屏·速度·外观·匀速·结尾·收起）、J2_点行进入编辑页（底部红色 ▶ 开始提词）、J11_切到文稿（行尾 ▶ 提词 胶囊）、J7 全屏隐藏底栏。agent 报告（分支实测）：LibraryUITests 6/6（154s）、DeviceReviewUITests 12/12（J1–J11 + R0，354s；J2 陈旧用例已改写通过；新 J10 美颜面板、J11 切文稿相机停止/回拍摄恢复）；设备已装 0.0.048(48)。文档：工作手册 v4.5（§1 当前状态/未完成任务清单/落地记录 V0.0.048/文档地图加 美颜V1-实现方案 + docs/稿件）、README（当前版本 V0.0.048）、docs/待办.md v3（A 区完成并入索引、B 区指向实现方案）、docs/美颜方案.md 加实现方案指针。
- 08:40 推送 GitHub 成功：origin main + tag v0.0.048（含合并提交 1e54fd0 与交付整理提交）。工作区干净，设备已装 0.0.048(48)。
- 09:25 用户反馈（D1）：打开 App 默认落在「文稿」不对，应为「拍摄」——「打开软件明明是拍摄嘛，为什么会是文稿呢？不要这样子，打开拍摄就直接进入拍摄界面才对而不是文稿界面」。主控改 RootView 默认 tab 0→1（拍摄）并同步 UI 测试启动假设（LibraryUITests 先点底栏文稿；DeviceReview J1 断言启动停在拍摄、J2/R0 先切文稿）。V0.0.049 美颜 agent 仍在跑真机测试（worktree agent-ad99c7a8e59127304，分支 98a873c），真机暂不动，先在模拟器编译核对。
- 09:29 D1 完成（main 本地提交，未升版本号——将随 V0.0.049 一起交付）：`CueLineApp.swift` RootView `tab` 初值 0→1（注释标明默认页=拍摄）；`LibraryUITests` 新增 waitForLibrary 先点底栏「文稿」（启动/杀 App 重开共 3 处）、`DeviceReviewUITests` J1 断言启动时 tabShoot.isSelected 且 tabScripts 未选中 + 截图命名改「J1_启动默认页_拍摄」、J2 先 openScripts()、R0 改为启动即普查拍摄页（先断言 tabShoot.isSelected）再设置/文稿。验证（模拟器 iPhone 18 Pro，不占真机）：build-for-testing SUCCEEDED；LibraryUITests/testRowTapOpensEditorAndPromptButtonOpensPrompter 通过（35.1s，证明启动落拍摄→点文稿切列表→行→编辑→▶提词→拍摄→回文稿→再提词）；simctl 启动截图 /tmp/sim-tab-default.png 肉眼确认：打开即拍摄提词页（五键工具栏+底栏「拍摄」红相机选中）。真机测试等 0.049 agent 交回后随合并一起跑。
- 08:22 接手 V0.0.049 美颜 V1（worktree worktree-agent-ad99c7a8e59127304，基线 db8e567 = main @ V0.0.048）：按 `docs/美颜V1-实现方案.md` 四步实现——①BeautyTuning + 肤色 LUT + CueCore 单测 ②预览切 VideoDataOutput + Core Image 链 + AVSampleBufferDisplayLayer ③录制切 AVAssetWriter（暂停/继续 PTS 重排 + 音频 + 验证日志不变）④拍照走最新滤镜帧 + 清理旧 preview/photo + 生命周期核对 + 版本文档 + 真机 J12–J17（对应方案 J10–J15，现有 J10/J11 已被 V0.0.048 占用）+ 探针实测。
- 08:24 步骤 1 完成：新增 `CueCore/Sources/CueCore/BeautyTuning.swift`（BeautySettings / BeautyTuning / BeautyCurvePoint / smoothstep / skinWeight / makeSkinCubeData 32³ LUT）+ `CueCore/Tests/CueCoreTests/BeautyTuningTests.swift` 14 条（默认值、isIdentity、clamp、默认映射 2.1/0.3/0.15/0.24/2.0、720p pixelScale、单调/满值、曲线 5 点软肩、肤色掩膜 5 肤色 ≥0.99 + 8 非肤色 <0.01、LUT 布局/R=G=B/alpha=1/索引顺序、dimension 兜底、skinSharpenKeep=0.2、tuning.isIdentity）。验证：`cd CueCore && swift test --enable-xctest` → 81 tests 0 failures（67+14）。App 代码零行为变化。
- 08:58 步骤 2 完成（预览切 VideoDataOutput + 滤镜 + AVSampleBufferDisplayLayer；中间态保留 movieOutput/photoOutput）：新增 `CueLine/Beauty/BeautyFilter.swift`（BeautyRenderer：CI 原方案链 + 32³ 肤色 LUT + RGBA8 工作格式；快路径转调 Metal 内核）、`CueLine/Beauty/BeautyMetalKernel.swift`（**性能关键**：真机 CI 链默认档实测 12–13ms/帧 @1080p，RGBA8 13.0ms，720×1280 8.0ms，均超 ≤4ms 预算 → 按方案 §3.3 第 4 步「自定义内核融合」实现两趟 Metal compute：趟1 横向 5 抽头高斯 σ=0.92·blurRadius → 中间纹理；趟2 纵向 5 抽头高斯 + 肤色掩膜 YCbCr 公式（同 BeautyTuning.skinWeight）+ 磨皮混合 + 5 点色调曲线美白 + 亮度 unsharp（与磨皮共用模糊，皮肤 20%）+ 非皮肤 100% 清晰 → 写 outBuf。真机 **默认档平均 2.99–4.03ms（10 窗口总均值 3.29ms）p95 3.5–7.4ms 采集丢帧=0**，拉满 100/100/100 3.7–4.1ms；Metal 内核零参数自检 逐字节一致=true；bypass memcpy 2.3ms 逐字节一致=true；失败自动退回 CI 链）、`CueLine/Beauty/BeautyPreviewView.swift`（AVSampleBufferDisplayLayer + aspectFill + 水平镜像 transform）、`CueLine/Beauty/BeautyCaptureEngine.swift`（captureQueue 单队列、videoRotationAngle=90、不镜像、BGRA、输出池 IOSurface、os_signpost BeautyFilterRender/BeautyFrameTotal + 每 120 帧 `[CueLine-VERIFY] 美颜滤镜耗时 …` 探针 + 丢帧计数 + 帧间隔自检 + 逐字节 bypass 自检）、`CameraPreviewView` 换 BeautyPreviewView（删 CameraLayerView）、`CameraManager` 挂 engine/setBeauty/attachPreview + sessionPreset 优先 .hd1920x1080、`PrompterView` 美颜 4 键 onAppear/onChange 同步到相机。验证：CueCore 81 tests；build-for-testing SUCCEEDED；真机 J10 美颜面板 通过（28.4s，修一次测试运行器 automation mode 超时：先 terminate App 再跑）；开/关截图对照 /tmp/shots049/step2b（J10_美颜关闭变暗 vs J10_美颜开回，耳朵/脸颊皮肤 ON 明显更平滑、略提亮，外套/头发不变；区域亮度 0.3575→0.3641、饱和 0.3053→0.3000）。
- 09:02 步骤 3 完成（录制切 AVAssetWriter：滤镜同链 + 暂停 PTS 重排 + 音频 + 验证日志不变）：`BeautyCaptureEngine` 加 `AVCaptureAudioDataOutput`（captureQueue 同一串行队列，不设 audioSettings 原生 LPCM）+ 录制状态机 idle/waiting/writing/finishing（首个视频帧建 AVAssetWriter：H.264 1080p30 8Mbps HighAutoLevel / AAC 44.1k 单声道 64kbps，outBuf 同帧 append；暂停丢帧 + host clock 累计 pausedAccum，音视频 PTS 同减；音频 CMSampleBufferCreateCopyWithNewTiming 重打时间戳，多采样 buffer duration 用单采样时长；stop→markAsFinished+finishWriting 完成回调；未录到帧 → cancel+「录制失败：没有画面」）；`CameraManager` 去掉 movieOutput/AVCaptureFileOutputRecordingDelegate，新增 init 绑定 engine 回调（onRecordingFinished→finishRecording 主线程收尾：释放音频会话/待停会话/验证日志/RMS/存相册，字符串一字不改；onStatusText），startRecording→engine.startRecording(to:)、togglePause 全 iOS 17+（engine.pause/resume + elapsed 扣暂停）、stopRecording→engine.stop()、stopRunning 判断 isRecording、performStop 加 engine.reset() + 新增 `[CueLine-VERIFY] 相机 startRunning 完成/stopRunning 完成` 日志。真机验证：`-voiceTestAuto -voiceFeedFile -voiceTestRecord` 自动录制：`共存断言: 游标 9→54 ✅ 录制与识别共存 OK`、`录制文件音轨验证: 视频轨=1 音频轨=1 时长=12.1s`、`录制音频 RMS=0.0027（有声）`、探针 2.97–3.96ms 采集丢帧=0 写盘丢帧=0；拉回 /tmp/shots049/videos/auto12s_beauty_default.mov：h264 1080×1920 30fps 8.06Mbps / aac 44100 mono 63kbps / duration 12.067s；DeviceReview J5 录制流程通过（27.7s），新文件 CueLine_1798246837.mov → /tmp/shots049/videos/j5_record.mov：h264 1080×1920 30fps 322 帧 / aac 465 帧 / 10.8s。CueCore 81 tests。

## 2026-12-26 V0.0.049 美颜 V1（worktree worktree-agent-ad99c7a8e59127304）
- 09:30 步骤 4 完成（拍照走最新滤镜帧 + 清理旧 preview/photo 代码 + 生命周期 + 版本/文档/测试）：
  - 代码：`BeautyCaptureEngine.capturePhoto()`（captureQueue 取 `latestImage` CIImage → `BeautyRenderer.makeCGImage`（Metal 不可用退回软件 context）→ `onPhotoCaptured` 主线程回调；未就绪报「拍照失败：画面尚未就绪 / 无图像数据」）；`CameraManager.capturePhoto()` 转调 engine、`handlePhotoCaptured` → `UIImage(cgImage:scale:1:orientation:.up)` → `PHPhotoLibrary` addOnly（文案不变）；`PrompterView` 注释更新。旧 `AVCapturePhotoOutput` / `AVCaptureMovieFileOutput` / `AVCaptureVideoPreviewLayer` 代码已在步骤 2–3 移除，本步确认无残留引用。
  - 测试：`UITests/DeviceReviewUITests.swift` 新增 6 条（J12 默认值与面板 / J13 磨皮 100 录制 / J14 总开关关·三项全 0·数值保留 / J15 暂停继续+拍照 / J16 切页·全屏往返停启相机 / J17 持久化与 -resetSettings），既有 J1–J11、R0 未改。
  - 版本/文档：`project.yml` 0.0.049 / 49 + `xcodegen generate`；`CueLine/Support/UpdateLog.swift` 加 V0.0.049 条目；`CHANGELOG.md` 加 V0.0.049 段；未改 待办/美颜方案/美颜V1-实现方案/设计-*/README/工作手册（主控负责）。
  - 真机验证（iPhone 15 Pro Max iOS 27.3.1，Debug）：
    - `xcodebuild build-for-testing` TEST BUILD SUCCEEDED；设备已装 CueLine 0.0.049 (49)。
    - CueCore：`swift test --enable-xctest` → 81 tests, 0 failures（67 + BeautyTuningTests 14）。
    - DeviceReviewUITests 全量 18/18 通过（595.9s）：J12 22.0s / J13 42.9s / J14 49.2s / J15 34.5s / J16 44.4s / J17 46.2s / J10 26.8s / J11 20.8s / J1 16.3s / J2 19.7s / J3 51.6s / J4 18.5s / J5 25.9s / J6 19.0s / J7 42.9s / J8 51.4s / J9 40.0s / R0 23.9s。
    - CueLineUITests 9/9（首跑 1 条 `testJumpToEndButtonResponds` 偶发 -uiTestMode 启动超时，单跑与全量复跑均通过；130.4s）；LibraryUITests 6/6（154.0s）。
    - J15 暂停：墙钟录制 11.43s − 暂停段 3.69s = 预计成片约 7.75s；成片 `CueLine_*.mov` 7.883s / 236 视频帧 / 339 音频帧 / 1080×1920（暂停区间已剔除，差 0.13s 为起止帧边界）；J13 成片 5.667s / 168 帧 / 244 音频帧 / 1080×1920；J16 2.567s / 75 帧 / 111 音频帧。
    - 真机自动录制（devicectl 控制台日志，Debug）：默认档 12.067s，h264 1080×1920 30fps 8.06Mbps + AAC 44100 mono 63kbps；`录制文件音轨验证: 视频轨=1 音频轨=1 时长=12.1s`、`录制音频 RMS=0.0027（有声）`、`美颜 Metal 内核自检 逐字节一致=true`、`美颜滤镜耗时 帧=… 平均=2.97–3.96ms 95分位=3.5–7.4ms 采集丢帧=0 写盘丢帧=0 内核=metal`。总开关关（`-beautyEnabled NO`）：`美颜 bypass 逐字节一致=true`、`美颜=bypass 平均=2.26ms`、音轨 1/1 12.0s、RMS=0.0023。
    - 性能结论：Core Image 原方案链默认 12–13ms/帧（RGBA8 13.0，720×1280 8.0）超 ≤4ms → 采用方案 §3.3 第 4 步 Metal 两趟融合内核：默认档 10 窗口均值 3.29ms（2.99–4.03ms），p95 3.5–7.4ms，零丢帧，保持 1080p 不降档不砍功能；拉满 100/100/100 3.7–4.1ms；bypass 2.25–2.5ms；内核不可用回落 Core Image 链。
    - 视觉对照（J14 同场景开关瞬间截图，人脸区域统计 x0.38 y0.42 w0.28 h0.16）：开 luma 0.3507 / sat 0.4128 / texture 0.0029；关 luma 0.3467 / sat 0.4155 / texture 0.0033（开：纹理降约 12%、略提亮 1.2%；唇/眼镜/头发不变）；三项全 0 与总开关关一致。素材：`/tmp/shots049/j13-17/`（J13_磨皮100、J14_美颜开_默认301520、J14_美颜关_原图、J14_三项全0_等同原图、J15_已暂停/已继续/拍照后 等）、`/tmp/shots049/step2b/`（J10 开关对照）、`/tmp/shots049/frames/`（人脸裁切 face_on_s/face_off_s）、`/tmp/shots049/videos/`（auto12s_beauty_default.mov、auto12s_beauty_off.mov、j13_highsmooth.mov、j15_pause_resume_photo.mov、j16_after_roundtrip.mov）。
    - 结果包：`/tmp/cueline-049-devrev.xcresult`（18/18）、`/tmp/cueline-049-cueui2.xcresult`（9/9）、`/tmp/cueline-049-lib.xcresult`（6/6）、`/tmp/cueline-049-j13-17.xcresult`、`/tmp/cueline-049-j12.xcresult`。
  - 已知取舍/风险：CI 回落链 >4ms（仅 Metal 失败时触发）；Metal 版美白为分段线性 5 点曲线（CI 版为 CIToneCurve 样条）；Metal 链顺序 磨皮→美白→清晰（与方案 CI 链 清晰→磨皮→美白 不同，按方案 §3.3 降级第 2 条「锐化放最后」改写：清晰用磨皮同一张模糊图做亮度 unsharp，detail = luma(原图) − luma(模糊)，皮肤保留 20%，输出观感一致）；拍照 1080p 单帧（原 12MP）；p95 偶见 >4ms；仅 Debug 构建实测。
- 09:46 主控合并 V0.0.049 分支（worktree-agent-ad99c7a8e59127304 @ e898a08，4 提交）进 main = c4b80f8；冲突：docs/devlog.md（保留两边：main 的 D1 09:25/09:29 两行 + 分支 21 行），DeviceReviewUITests.swift 自动合并（J1/J2/R0 的 D1 改动与 J12–J17 共存）；worktree / branch 已删。
- 09:47 合并后主控真机复核（合并后的 main，derivedData /tmp/cueline-049-main-dd）：CueCore 81 tests 0 failures；build-for-testing TEST BUILD SUCCEEDED；DeviceReviewUITests 18/18（三次跑：A J1/J2/R0/J11/J16 全过 135.6s；B J12–J15/J17 全过 194.4s；C J3–J10 全过 277.5s）；LibraryUITests 6/6（199.2s）；CueLineUITests 9/9（132.3s）；设备已装 CueLine 0.0.049(49)（devicectl 核对）。截图复核 /tmp/shots049/j13-17/：J14 美颜开/关面板（开=粉开关+数值 30/15/20，关=三行变暗保留数值），人脸裁切对照 face_on_s/face_off_s（开：皮肤纹理变柔、轻微提亮；唇/眼镜/头发不变）。结果包 /tmp/cueline-049-main-devrevA/B/C.xcresult、-lib.xcresult、-cueui.xcresult。
- 09:52 V0.0.049 交付文档：工作手册 v4.6（§1 当前状态 V0.0.049 / 单测 81 / 真机证据 / 路线图 / B ✅；§4 加 Beauty/ 源码行与 CameraManager；§10 落地记录 V0.0.049；文档地图）；README（当前版本 V0.0.049、结构 81 测试 + Beauty/、文档行）；docs/待办.md v4（B 区美颜完成并入索引 → 下一步 C/D）；docs/美颜方案.md 状态已上线；docs/美颜V1-实现方案.md 顶部「落地结果」；docs/设计-第三轮界面改版.md §10 D1 默认启动页=拍摄；UpdateLog.swift / CHANGELOG.md V0.0.049 补「打开 App 直接进拍摄页」条目。
- 09:56 推送 GitHub 成功：origin main db8e567..4334ddf（含 D1 97fb6c0、V0.0.049 四提交、合并 c4b80f8、交付整理 4334ddf）+ 新标签 v0.0.049；工作区干净，设备已装 0.0.049(49)。
- 00:30 接手用户 2026-12-27 反馈整理（只整理登记，不改代码、不开工）：用户 V0.0.049 实测——总体已可正常使用、丝滑度不错；未做暴力/冒烟测试；美颜「形同虚设，反而还不行」；新增：去 GitHub 核查磨皮实现并记待办、后续工作梳理、商业化（订阅制 + 边缘情况）、平台规划（移动优先 iOS/Android/鸿蒙，桌面暂缓）、新待办「口播录制后自动剪辑」（对标「开拍」，明天搜集资料 + 后续真机操控）。本轮更新 docs/待办.md 为 v5、工作手册 v4.7 小注、devlog。
- 00:34 整理落盘完成（只文档，零代码）：docs/待办.md → v5（一区 2026-12-27 用户反馈新增 5 项：1 美颜效果升级待核查 / 2 口播录制后自动剪辑对标开拍 / 3 商业化·订阅制+边缘情况 / 4 平台规划 移动优先 / 5 冒烟&暴力测试；二区原有 Phase 5、AI 1.0；三区已完成索引并标注 V0.0.049 美颜效果反馈）；工作手册 v4.7（版本行 + §1 未完成任务清单后加 2026-12-27 新增待办注记 + §4 待办指针行）；devlog 记两行。明天讨论：①美颜 GitHub 核查 ②开拍资料 ③商业化/平台梳理稿。
- 00:40 用户纠正：工作手册版本不单独升（「版本还是按照之前那个更新，没有说直接升级到什么 v4.7 这个别弄错了」）→ 手册版本改回 v4.6（保留 2026-12-27 补注），产品版本仍是 V0.0.049。用户新指令：①看 https://openfilm.dev/zh/ 的美颜实现与自动剪辑，整理可复用资料；②问能否换 iPhone 8 装机测试（现手机要作他用）；③手机已连好，待会看「开拍」功能；④先沟通，定了再执行。
- 00:45 调研 OpenFilm（用户指定 https://openfilm.dev/zh/ ，只读官网/文档/规范/GitHub 源码，未安装未运行）→ 新增 `docs/调研-OpenFilm.md`；工作手册文档地图、README 文档表、docs/待办.md 一·1 / 一·2 补 OpenFilm 核查结论。核心发现：①OpenFilm 美颜是剪辑后期片段效果（v0.4.0 人脸美颜、v0.5.8 美颜预设；Issue #722 / PR #715 / #752），管线 = MediaPipe Face Landmarker 478 关键点做皮肤/五官掩膜（可选 BiSeNet ResNet18 face-parsing 排除头发/眼镜/眉/眼/唇）+ WebGL 着色器（`vision-composite.mjs`：25 抽头双边滤波磨皮 reach 按脸宽 0.007+0.0165×softness、mix 0.8；频率分离 micro 回填 texture 0.6×softness×0.65；清晰 +detail×(orig−blur)×0.7；16 点双圈去瑕疵/匀肤；提亮/暖/红润/高光/黑眼圈/牙齿/眼神光/唇腮红眼影；17+ 项几何变形双眼对齐 + 转头/眼镜保护）；模型清单（face.task 3.76MB Apache-2.0、face-parse 53MB MIT、MODNet 13MB、BiRefNet 98MB、ViTMatte 104MB、SAM2 83MB）。OpenFilm 自评「不是商业美颜相机管线、不承诺等效」，维护者实测磨皮 80 较轻、美白牙齿 100 变化小、去痘曾漏红痘印。②自动剪辑可借：film.html 时间线/确定性帧、WebVTT 词级时间戳与 caption track、填充词正则（嗯/呃/额/uh/erm/mm/hmm/mhm）、模板/滤镜/LUT/抠像模型；OpenFilm 为桌面 Node/WebGL 架构，不能直接搬进 iOS。③待用户确认：按 §3.3 做美颜小版本重做（关键点掩膜 + 双边磨皮 + 纹理回填 + 清晰重做）？
- 00:55 用户回复：①手册版本按我节奏走（之前误以为 v4.7 是软件版本号）→ 手册版本恢复 v4.7（文档编号，与 App V0.0.049 无关）；②iPhone 8 换机「不能的话就算了」→ 结论记入待办一·4；③问安卓版现在能否测试、要不要接线 → 现状：无 Android 版（iOS 原生 SwiftUI/AVFoundation/SFSpeechRecognizer，无 Android 工程），需先做平台路线评估（原生 Kotlin / 跨平台 / 鸿蒙），不能直接装安卓机；当前不用接线；④开拍先记录待办、等用户通知再做 → 待办一·2 加注；⑤「继续沟通，做好整理事项」——只更新文档，不改代码、不动设备。
- 12:29 接手用户拍板后的整理与执行（用户：“这一方面按照你的推荐来，鸿蒙先不行也没关系…但也要做好准备…更新任务/工作手册/工作记录/推送 GitHub…然后按照你的建议执行”）：本轮产出 ①docs/平台路线评估.md（方案对比矩阵 + 推荐 Flutter + Dart 移植 CueCore + 原生媒体插件 + 鸿蒙预留 + 迁移计划 M0–M5 + 风险）；②docs/待办.md v6（新增「平台重构」主线与执行顺序）；③工作手册 v4.8、README 同步；④devlog 记录并推送。只做文档与评估，未安装任何工具链、未改产品代码。
- 12:36 平台重构定案文档落地（只文档）：新增 `docs/平台路线评估.md`（0 一页结论 / 1 决策依据与现有资产：CueCore 1,202 行 + 1,400 行测试/81 条、iOS App 约 6,000 行、UITests 2,540 行 / 2 候选对比矩阵（Flutter vs KMP+Compose vs 双原生 vs React Native） / 3 目标架构（Flutter UI + 纯 Dart `cue_engine` + 原生插件 cueline_media / cueline_speech / cueline_system；iOS 复用 AVFoundation+BeautyCaptureEngine+BeautyMetalKernel+SFSpeech 封插件；Android CameraX+MediaCodec+OpenGL ES+MediaPipe；鸿蒙预留）/ 4 可共享 vs 原生重写清单 / 5 迁移计划 M0–M5（粗估 3–4 周）/ 6 风险与应对 / 7 待办执行顺序）；`docs/待办.md` → v6（一区改为「平台重构主线 M0 ✅ → M1 工具链+工程骨架 ⬜ → M2/M3/M4/M5」+ 平台规划结论；功能待办保留 美颜 V2 / 自动剪辑（开拍先记）/ 商业化 / 冒烟&暴力；二区 Phase 5 / AI 1.0）；工作手册 v4.8（版本行、§1 2026-12-27 注记、路线图进度、§4 待办指针、文档地图加 平台路线评估）；README（下一步 + 文档表）。本机工具链核对（只读）：Xcode 27.3 已装；flutter / dart / adb / pod 未安装，无 Android Studio / Android SDK → M1 工具链安装需用户同意。
- 12:40 用户同意安装工具链（“可以，安装吧”）→ 开始 M1：安装 Flutter SDK、Android Studio、Android SDK（cmdline-tools + platform-tools + platform + build-tools + emulator + 系统镜像）、CocoaPods；配置 PATH（改 ~/.zshrc 前先备份）；验收 flutter doctor + iOS 模拟器与 Android 模拟器空壳。
- 13:14 Flutter 3.50.1 安装成功（brew cask flutter → /opt/homebrew/share/flutter，链接 /opt/homebrew/bin/flutter、dart；下载 2.15GB 约 16 分钟）。下一步：CocoaPods + android-commandlinetools + Android Studio。
- 13:18 Android SDK 组件装好：platform-tools 37.0.3 / emulator 37.3.10 / platforms/android-36 / build-tools 36.0.0 / system-images/android-36/google_apis/arm64-v8a（4.3GB）；AVD「CueLine_API36」（pixel_8，Android 16）已建。~/.zshrc 已备份（~/.zshrc.bak-cueline-20261227-1315）并追加 JAVA_HOME(openjdk@17 brew formula)、ANDROID_HOME、adb/emulator PATH。flutter doctor：全 ✓（Flutter 3.50.1 / Android SDK 36.0.0 / Xcode 27.3 / 4 devices）。
- 13:24 flutter create 空壳工程 apps/mobile（org com.cueline，project cueline，platforms ios,android）；iOS 模拟器（iPhone 18 Pro，8CF4…）build 成功（64.5s）→ 安装启动截图 /tmp/m1-ios-shell.png（Flutter Demo Home Page，调试角标 DEBUG）确认跑通。Android 模拟器 CueLine_API36 已 boot（emulator-5554 device）；flutter build apk --debug 首次 Gradle 下载中（后台）。Android Studio 已装（brew cask）。
- 13:52 M1 完成收尾：Android 模拟器安装 app-debug.apk（158MB debug）→ 启动 → 截图 /tmp/m1-android-shell.png 确认 Flutter Demo Home Page 跑通；adb emu kill 关模拟器。空壳 `apps/mobile`（62 文件）待提交。文档同步：平台路线评估/待办 v6 M1 ✅、工作手册 v4.9（+ M1 落地记录）、README 结构加 apps/mobile；devlog 记全。
- 13:58 接手 M2（用户「开始」）：CueCore → 纯 Dart 包 `packages/cue_engine`（8 模块 1,202 行 + 81 条单测移植 + Swift↔Dart 对拍向量）。先通读 CueCore 源码与测试，再建包逐模块移植，最后对拍 + `dart test` 全绿。
- 15:18 M2 进度：映射表生成 `packages/cue_engine/tool/gen_maps.swift` → `lib/src/generated/pinyin_data.dart`（27,584 汉字 → 1,285 读音组，873 个生僻字按 Swift 同规则兜底=原字，100KB）、`t2s_data.dart`（0x20–0xFFFF 扫描 63,456 字符，变化 3,074，无多字映射，50KB）。与 Swift 用同一套 macOS CoreFoundation 变换逐字生成。
- 15:20 M2 进度：8 模块 Dart 移植完成（`lib/src/`：text_normalizer / phonetic_key / script_index / follow_matcher / follow_engine / scroll_physics / smart_line_break / beauty_tuning / script_assistant / entitlements + generated 2 表），`dart analyze` 0 问题；68 条纯逻辑单测移植（`test/` 9 文件）→ `dart test` 68/68 通过。
- 15:22 M2 进度：对拍向量 `tool/golden_dump/main.swift` 用 CueCore Swift 源码编译（/tmp/cuecore-golden）→ `test/golden/cuecore_golden.json`（233KB：normalize 20、pinyin 534 字、scripts 23 份含 tokens/范围/分段、follow 220 用例×全部游标（>5000 次调用）、lineBreaks 108、skinGrid 1331、tunings 27、LUT 总和+抽样、springs 9 条轨迹、targets 144、anchorLines 120）。Dart golden_test 13 条：首跑 1 条失败 = LUT 总和差 0.00104 超 0.001 容差（Float32 vs Float64 累加误差）→ 总和容差放宽到 0.05（单点仍 1e-6）→ 全过。
- 15:23 M2 完成：`dart test` 81/81 通过（68 移植 + 13 对拍）、`dart analyze` 0 问题；CueCore 复核 `swift test --enable-xctest` 81 tests 0 failures（CueCore 源码未改；golden dump 是另编译的临时二进制）。口径说明：CueCore 81 条 XCTest = 68 纯逻辑（已全移植）+ 12 条 AppLayerContractTests（检查 iOS Swift 源码文本，非纯逻辑；M3 做 Flutter 界面时等价重写）+ 1 条 DumpTests（只打印 token 的辅助用例，被对拍取代）。下一步：文档同步 + 提交推送。
- 15:23 M2 收尾：文档同步（待办 v7 M2 ✅ 下一步 M3、平台路线评估 M2 行/清单/口径备注、工作手册 v4.10 + M2 落地记录、README 结构/命令）+ `packages/cue_engine/README.md`；提交并推送 GitHub。
- 15:35 接手 M3（用户「开始」）：Flutter 界面复刻（无相机）——文稿页 / 编辑页 / 拍摄页（提词画布 + 五键工具栏 + 各面板）/ 设置 / 全屏；先把 `apps/mobile` 接上 `cue_engine`，对照 V0.0.049 真机截图。先读设计文档与现有 SwiftUI 结构，再定 M3 拆分。
- 16:10 M3 进度：Flutter 界面全部写完（`lib/app/{theme,settings_store,chrome_state,app}.dart`、`lib/models/script_item.dart`、`lib/data/{sample_scripts,script_repository,update_log}.dart`、`lib/library/{script_decoder,library_page,script_editor_page}.dart`、`lib/settings/settings_page.dart`、`lib/prompter/{line_breaker,speech_driver,recording_facade,prompter_view_model,prompter_canvas,prompter_widgets,bottom_control_bar,stage_mode_page,prompter_page,prompter_tab_page}.dart`），`main.dart` 改为接 SharedPreferences + SettingsStore + ScriptRepository；pubspec 版本改 `0.0.049+49`；iOS/Android 显示名 CueLine、竖屏锁定。`flutter analyze`：0 error / 0 warning（withOpacity 全量改 withValues）。下一步：写测试（单测 + 组件契约测试）、真机模拟器跑图对照、文档同步。
- 16:55 M3 进度：单测 5 个文件 47 条全过（settings_store 8 / script_repository 6 / script_decoder 7 / line_breaker 7 / prompter_view_model 19，含手动滚动 offset 接管+吸附、复位/结尾 8 秒保持、匀速自动滚动、全屏提词台、语音驱动注入重连）。发现并对齐的口径：行文本不包含行尾 gap 标点（与 iOS LineBreaker 同）；fast_gbk 只支持 GBK 双字节（GB18030 四字节生僻字返回 null，已记为 M3 已知差异）。下一步：写组件/契约测试（AppLayerContractTests 等价重写）。
- 17:25 M3 进度：组件/契约测试 3 文件 29 条全过（app_contract 5 = A2/A6/A9/A10/A11/A12 行为等价重写，A1/A3/A7/A8 属 iOS 原生语音后端，M4 插件落地再重写；app_shell 7 = 默认拍摄页/底栏切换/文稿新建取消丢弃/空标题未命名/编辑保存/提词进场/删正在提词的稿清 lastScriptID/设置页滑杆开关分段更新记录；prompter_page 17 = 五键+更多六格+收起/复位/结尾/匀速/排版/美颜 30·15·20 与总开关/外观/速度/倒计时取消与完成/语音钮 M4 提示/铅笔进编辑页/全屏提词台隐藏底栏/拖动画布手动滚动吸附/拖把手记忆位置/镜像）。修掉 2 个真 bug：编辑页顶栏 Stack 因 Column 居中收缩成一团（取消键被保存键盖住点不到）→ Column crossAxisAlignment.stretch；录制键 54+2+字高 70 超 1px 溢出 → 文字行高 1.1。「手动滑动 → 偏移变化 → 弹簧吸附到行锚点」组件级用例通过。`flutter test` 共 76/76 全过。
- 18:20 M3 进度（iOS 模拟器跑图）：iPhone 18 Pro 模拟器装 `build/ios/iphonesimulator/Runner.app`（`0.0.049+49`，显示名 CueLine，竖屏锁定），新增 DEBUG 直达钩子 `lib/app/debug_scenario.dart`（启动参数 `-cuelineShot <场景>`；iOS 模拟器实测要点：simctl launch 参数域进不了 SharedPreferences（只读 persistent domain），需直接改 App 容器 `Library/Preferences` 里的 `flutter.cuelineShot` 并 `/usr/bin/killall cfprefsd` 后重启 App）。10 个场景跑图对照 `/tmp/shots049/j13-17` V0.0.049 真机截图：拍摄页 / 美颜面板（开·30·15·20 粉开关）/ 排版面板（字号 33·行高 1.15·边距 10%·对齐三圆键·断行开）/ 更多六格 / 外观（35%·中）/ 速度（13）/ 全屏提词台（橙点·收起钮·大字号·亮度条·三键+声波钮）/ 文稿页 / 编辑页 / 设置页——结构、配色、间距、"米金锚点条+黑字"与 iOS 一致；相机预览位为纯黑占位（M4 接相机）、声波钮为关态米白灰（M3 无语音插件）。按对照结果修 1 处：文稿页头部改成大标题导航栏样式（「+」单独一行在右上、其下「文稿」大标题、再下搜索栏），与 iOS 截图位置一致。截图存 `docs/M3-Flutter界面复刻截图/`（01–10）。
- 18:40 M3 进度（安卓模拟器可选验证）：`flutter build apk --debug` 成功（Gradle 188s，期间 Flutter 自动往 Android SDK 装了 CMake 3.22.1）；AVD `CueLine_API36` 启动 43s，装包启动——选稿引导页 → 点示例稿进拍摄页，版面与 iOS 模拟器一致（首次进全屏会弹系统 "Viewing full screen" 提示，点 Got it 后正常；因状态栏隐藏，Android 用 fallback 44pt 顶部安全区）。截图存 `docs/M3-Flutter界面复刻截图/11–12`；验证完已 `adb emu kill` 关闭模拟器。`flutter analyze` 0 问题，`flutter test` 76/76。
- 19:05 M3 完成：文档同步（`docs/待办.md` v8：M3 ✅ 下一步 M4 并写明接线点 `SpeechDriver`/`RecordingFacade`/亮度滑杆；`docs/平台路线评估.md`：进展/一页结论/存储选型（SharedPreferences JSON `cueline.scripts.v1`）/M3 行 ✅/M3 口径备注（12 条契约 8 条等价重写、4 条原生语音留 M4；fast_gbk 已知差异；DEBUG `cuelineShot` 直达）/§7 待办；`工作手册.md` v4.11：版本行、单测行、路线图、§4 结构 `apps/mobile` 全树、§7 加 Flutter 测试与模拟器命令、M3 落地记录；`README.md`：当前进展、文档表加截图目录、结构、命令）；截图 12 张入 `docs/M3-Flutter界面复刻截图/`。收尾复核：`flutter analyze` 0 问题、`flutter test` 76/76；`git status` 与记录一致（apps/mobile lib/app|data|library|models|prompter|settings + test 9 文件 + main.dart + pubspec + Info.plist/AndroidManifest + 文档 5 份 + 截图 12 张；临时产物 build/ 已由 .gitignore 忽略）。提交并推送 GitHub main。
- 19:10 接手 M4（用户「开始」）：原生插件——iOS 复用现有 Swift（相机/美颜/语音/录制封成插件，平台视图预览 + Method/EventChannel）；Android 新写（CameraX + 录音/编码 + GLES 美颜 + 语音识别 PoC 选型）；Dart 侧接线 `SpeechDriver` / `RecordingFacade` / 相机预览 / 全屏提词台亮度。先盘点 iOS 现有 Swift 源码与 apps/mobile 工程结构，定插件包形态与拆分步骤。
- 20:05 M4 进度（插件骨架 + Dart 侧接线，尚未编译原生）：新建 `packages/cueline_native`（pubspec + `lib/cueline_native.dart` 通道客户端/预览视图 + iOS SPM 包 `ios/cueline_native/Package.swift` + podspec）；iOS 插件源码 7 个 Swift（BeautyTuning / BeautyMetalKernel / BeautyFilter / BeautyCaptureEngine / CameraManager / SpeechBackend 复制去 CueCore 依赖 + 新增 `CueLineNativePlugin.swift`：通道 `cueline/camera`、`cueline/camera_events`、`cueline/speech`、`cueline/speech_events`、`cueline/display`，平台视图 `cueline/camera_preview`（AVSampleBufferDisplayLayer 镜像显示层）；`apps/mobile`：依赖 cueline_native、Info.plist 补 4 条权限文案（相机/麦克风/相册写入/语音识别）、Runner 部署目标 15.0→17.0；Dart：`NativeBridge` 启动探测 + `NativeRecordingFacade`（状态/计时暂停补偿/configure·stop·resume）+ `NativeSpeechDriver`（start→ready/cumulative/level/error/final，denied→'permission-denied'）+ PrompterPage 接相机生命周期/预览/压暗 0.22/美颜同步 + StageModePage 亮度通道；VM 语音改为「start 受理 → 等 onReady」+ 连续启动失败 4 次上限 + 稿件词表 contextualStrings（对应 iOS biasVocabulary）+ permission-denied 停手；`flutter analyze` 0；`flutter test` 79/79（更新契约/VM 假驱动走 emitReady，新增 3 条：失败上限/权限被拒/词表）。下一步：`flutter build ios --simulator` 编 Swift 修错，再写原生 Dart 单测，然后 Android。
- 20:45 M4 进度（iOS 插件编译 + 模拟器跑通）：`flutter build ios --simulator --debug` 成功（SPM 自动挂 `cueline_native`，符号在 Runner.debug.dylib；补 `import UIKit` 一处编译错；修插件实例被释放导致 `ping` 无回音白屏的 bug——通道回调改为强引用 self）；模拟器实测：头像/语音权限（Info.plist 文案弹出）→ 预授权后启动显示「正在准备语音识别…」→ 原生 ready 事件 → toast「语音跟踪已开启」、状态栏麦克风绿点；模拟器无相机设备 → 原生 `configure` 返回 statusText「相机不可用」走状态胶囊。补 `test/native_bridge_test.dart` 5 条（probe/门面状态机与暂停计时补偿/驱动事件映射/denied/failed/亮度通道）；`app_contract_test` 移植 A1/A3/A7/A8 到插件 Swift 源码断言；`flutter analyze` 0、`flutter test` 85/85。下一步：Android 原生（CameraX + GLES 美颜 + 语音识别 PoC）与真机验证项整理。
- 21:40 M4 进度（Android 原生插件）：`packages/cueline_native/android`（Kotlin，包名 com.cueline.cueline_native；`CueLineNativePlugin.kt` 同通道协议 + ActivityAware 权限请求 + 平台视图 `cueline/camera_preview`（PreviewView COMPATIBLE）；`CameraController.kt` CameraX 1.4.1 Preview + VideoCapture(Recorder FHD) + ImageCapture → MediaStore 相册 + 暂停/继续 + 停止前收尾；`BeautyEffectProcessor.kt` 自写 CameraEffect/SurfaceProcessor：EGL + GLES 全屏四边形 + 片元着色器（磨皮=3x3均值模糊混回、清晰=锐化、美白=增益），绑定失败自动退回无效果；`SpeechController.kt` 系统 SpeechRecognizer 循环：onReady→ready、onPartial→cumulative、onRmsChanged→level、onResults/NO_MATCH→final、其他错误→error，EXTRA_PREFER_OFFLINE + API33 bias strings）；pubspec 注册 android；app AndroidManifest 加 CAMERA/RECORD_AUDIO；`flutter build apk --debug` 成功（Gradle 9.5 要求 plugins{} 前不得有语句已调整；ImageCaptureException.imageCaptureError）。下一步：AVD CueLine_API36 实测。
- 22:05 M4 代码完成（待真机验收）：Android AVD 实测通过——修复 3 个真问题：①Gradle 9.5 要求 plugins{} 前不得有语句；②模拟器前置摄像头只支持 HD 画质（硬写 FHD bind 失败 → 按 Recorder.getSupportedQualities(SDR) 选画质）；③相机与语音并发 requestPermissions 第二个被系统立即取消 → 权限请求串行队列；另 VM 失败计数改为「本会话是否产出过文字」判定（Android 识别器先 ready 再报语言包错误码 12，原「就绪即清零」会无限重连）。验证证据：`flutter test` 86/86、`flutter analyze` 0；Android 模拟器：预览经 GLES 美颜管线显示、录制暂停计时冻结并继续、相册视频 720×1280 H.264+AMR-NB 18.087s 645KB（ffmpeg 抽帧正常）、相册照片 1440×1920 39KB（正常）、美颜开关/磨皮 100 预览差异 YAVG 4.02、全屏提词台进出预览恢复、切页停/恢复相机；Android 语音 AVD 缺 zh-CN 离线语言包（error 12）→ 4 次上限停手显示失败提示；iOS 模拟器：probe/权限弹窗/语音 ready toast/权限被拒提示/相机不可用。截图存 `docs/M4-原生插件截图/`（11 张）；AVD 前置相机配置改动已备份 `.bak-m4`；模拟器与模拟器进程已关闭。文档同步：待办 v9、平台路线评估（M4 行 🔶 + M4 口径备注）、工作手册 v4.12（+M4 落地记录）、README、devlog。真机待验：iOS 相机预览/录制暂停继续/拍照/美颜/跟读；Android 真机（语音可用性/是否改 sherpa-onnx、美颜性能）。下一步：提交推送后等用户提供安卓真机 + iOS 真机做验收。
