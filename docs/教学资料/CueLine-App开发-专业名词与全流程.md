# CueLine App 开发：专业名词与全流程

> 用途：教学 / 直播分享 / 带别人做实操
> 资料版本：2026-12-27 晚（对应仓库状态：M0–M3 已完成；M4 原生插件「代码完成、模拟器实测通过、待真机验收」；M5 未开始；App 版本仍 V0.0.049）
> 读者：计算机新手。不需要知道代码具体怎么写，但要能讲清「这个 App 是怎么一步步做出来的」。

---

## 1. 封面与导读

### 1.1 一句话认识 CueLine

**CueLine 是一款「语音跟读提词器」App**：把稿子导进手机，对着镜头开口读，屏幕上的文字就跟着你的声音往下走——念稿外的话它停、回到稿子它接上、跳读它自己找回；同时支持前置相机美颜、录制（可暂停 / 继续）和拍照。目标平台 **iOS + Android**，全程本地运行、零上传。

### 1.2 三句话版本（直播开场可直接用）

1. **它是干什么的**：你念到哪，屏幕上的字就跟到哪；插话它等，跳段它找回。
2. **它现在在哪一步**：iOS 原生版 V0.0.049 已可用、冻结作「参照版」；Flutter 跨平台重构走到 M4——原生插件代码完成、模拟器实测通过、**待真机验收**；M5 真机验收 & 切换未开始。
3. **它是怎么做的**：Flutter 一套界面跑 iOS + Android，核心算法移植成纯 Dart 引擎 `cue_engine`，相机 / 美颜 / 语音每端写一份原生插件 `cueline_native`。

### 1.3 这份资料怎么用（三种用法）

| 用法 | 怎么用 | 重点章节 | 大约用时 |
|---|---|---|---|
| 教学 | 从第 1 章顺着讲，边看架构图边讲名词，用「四栏结构」（目标 / 做了什么 / 怎么验证 / 工程思维）讲每个里程碑 | 1 → 2 → 3 → 4 → 5 | 60–90 分钟 |
| 直播分享 | 用「一页看懂项目」开场 → 讲「直播必讲 10 个核心词」→ 讲总流程 → 挑 3 个真实踩坑 → FAQ 兜底 → 速查卡收尾 | 2 → 3.6 → 4.1 → 5 → 7 → 8 | 30–60 分钟 |
| 实操带练 | 打开终端照第 6 章一步步敲：先跑测试、再开模拟器；全程可对照截图 | 6 + 8 | 90–120 分钟 |

### 1.4 阅读路线

- **15 分钟速览**：第 1 章 → 第 2 章（两张图 + 8 条验收口径）→ 第 8 章速查卡。
- **系统学习**：第 1 → 2 → 3 → 4 → 5 章，按顺序；每章末尾都有可直接照读的表。
- **直播前准备**：第 8 章速查卡 → 第 3.6 节「直播必讲 10 个核心词」→ 第 7 章 FAQ。
- **带人实操**：先看 6.1「两档带练方式」和 6.2「环境清单」，再按 6.3 的步骤走。

### 1.5 读之前先知道的三条约定

1. **数字都有出处**：本文所有数字、日期、结论都来自仓库文档（文末「资料来源」），没有编造；状态截至 2026-12-27 晚。
2. **「已做」和「待验」分得清**：M4 写的是「代码完成、模拟器实测通过、待真机验收」——这不是「完成」，真机没测完就打不了勾。
3. **版本号不动**：M2 / M3 / M4 是重构里程碑，不对外交付新版本，App 版本仍是 **V0.0.049**。

---

## 2. 一页看懂项目

### 2.1 项目全景（一页事实表）

| 问题 | 一句话答案 |
|---|---|
| 产品是什么 | 语音跟读提词器（voice-following teleprompter）；对标 QCam 的智能跟读（`docs/qcam-对标笔记.md`） |
| 产品承诺 | 稿子导入、开口朗读、文字跟着走；念稿外的话它停；回到稿子它接上；跳读它找回；全程本地运行、零上传 |
| 现在有哪些版本 | ① iOS 原生版 **V0.0.049**（已可用，冻结新功能，作「参照版」）；② Flutter 跨平台版（**重构中**：M0–M3 已完成，M4 代码完成待真机验收，M5 未开始） |
| 目标平台 | iOS + Android；鸿蒙本轮不做但预留；桌面端暂不考虑 |
| 技术路线 | Flutter 界面 + 纯 Dart 引擎 `cue_engine` + 原生插件 `cueline_native` |
| 版本号规则 | 一律 0.0.0xx 递增，每次交付 +0.001，不许跳大版本；交付时三处同步（`CHANGELOG.md`、`CueLine/Support/UpdateLog.swift`、`project.yml`） |
| 当前第一优先 | 提词器方框及滚动要「丝滑」（用户原话：别的能忍，这个忍不了） |
| 验收口径 | 8 条（见 2.5）+ 补充体验条款 |
| 测试现状 | CueCore 81 条；`cue_engine` 81/81；`apps/mobile` 86/86；`flutter analyze` 0 问题；`dart analyze` 0 问题 |
| 真机现状 | 参照版 V0.0.049 在 iPhone 15 Pro Max（iOS 27.3.1）实测通过：DeviceReviewUITests 18/18、CueLineUITests 9/9、LibraryUITests 6/6；**跨平台版真机未验**（M4 待验） |
| 仓库里有什么 | iOS 参照版一套（`CueCore/` + `CueLine/` + `UITests/`）+ 跨平台版三个包（`apps/mobile/`、`packages/cue_engine/`、`packages/cueline_native/`）+ `docs/` |

**产品能力小地图（讲话时可以先摊开这张）**

- **提词**：语音跟读、丝滑滚动（弹簧）、智能断行、排版（字号 33 / 行高 1.15 / 边距 10% / 对齐）、外观（浓度 35% / 高度 中）、速度（档位 13 = 78pt/s）、全屏提词台、录制倒计时（默认 3 秒）。
- **拍摄**：前置相机预览、美颜（磨皮 30 / 美白 15 / 清晰 20 + 总开关）、录制（可暂停 / 继续）、拍照。
- **文稿**：文稿库（新建 / 粘贴 / 导入 .txt / .md，解码 UTF-8 / UTF-16 / GBK）、编辑、搜索、左滑编辑 / 删除、长按菜单。
- **设置**：显示与排版、固定速度、镜像翻转、录制倒计时、版本与更新（V0.0.049 + 31 条更新记录）。

### 2.2 仓库目录地图

| 目录 / 文件 | 是什么 | 一句话 |
|---|---|---|
| `CueCore/` | iOS 参照版引擎（纯 Swift 包） | 8 模块 1,202 行、81 条测试；对拍向量来源 |
| `CueLine/` | iOS 原生 App（SwiftUI，iOS 17+） | V0.0.049 参照版：Prompter / Beauty / Voice / Library / Settings / Models |
| `UITests/` | iOS 真机 UI 测试 | CueLineUITests / LibraryUITests / DeviceReviewUITests 等 |
| `packages/cue_engine/` | 纯 Dart 核心引擎（M2） | CueCore 的 Dart 移植，81 条测试（68 移植 + 13 对拍） |
| `apps/mobile/` | Flutter 跨平台 App（M3 界面 + M4 接线） | `lib/{app,library,prompter,settings,data,models}` |
| `packages/cueline_native/` | 原生媒体插件（M4） | iOS Swift + Android Kotlin + Dart 通道客户端 + 相机预览平台视图 |
| `docs/` | 文档、截图、调研 | 平台路线评估、待办、devlog、M3 / M4 截图、教学资料 |
| `docs/教学资料/` | 本资料所在目录 | 教学 / 直播 / 实操材料 |

### 2.3 三层架构图（Mermaid）

```mermaid
flowchart TD
    subgraph L1["1 Flutter 界面层 · apps/mobile · 一套 Dart 代码跑 iOS + Android"]
        direction LR
        UI1["lib/app<br/>主题 · 设置存储 · 根容器 + 底栏 · 截图直达"]
        UI2["lib/library<br/>文稿页 · 编辑页 · 导入解码"]
        UI3["lib/prompter<br/>PrompterViewModel · 提词画布 · 五键工具栏 · 全屏提词台<br/>SpeechDriver / RecordingFacade 接口 · NativeBridge · NativeSpeechDriver · NativeRecordingFacade"]
        UI4["lib/settings<br/>设置页"]
        UI5["lib/data + lib/models<br/>文稿库存储 · ScriptItem"]
    end

    subgraph L2["2 纯 Dart 核心引擎 · packages/cue_engine · 零 Flutter 依赖"]
        direction LR
        E1["text_normalizer · phonetic_key · script_index"]
        E2["follow_matcher · follow_engine"]
        E3["scroll_physics · smart_line_break"]
        E4["beauty_tuning · script_assistant · entitlements"]
        E5["generated：pinyin_data 27,584 字 · t2s_data 3,074 字"]
    end

    subgraph L3["3 原生插件 · packages/cueline_native · 每端一份"]
        direction LR
        N1["iOS Swift / SPM<br/>CueLineNativePlugin · CameraManager · BeautyCaptureEngine<br/>BeautyMetalKernel · BeautyFilter · BeautyTuning · SpeechBackend"]
        N2["Android Kotlin<br/>CueLineNativePlugin · CameraController · BeautyEffectProcessor · SpeechController"]
    end

    subgraph L4["4 平台能力"]
        direction LR
        P1["iOS：AVFoundation · Metal · SFSpeechRecognizer · Photos · UIScreen"]
        P2["Android：CameraX · OpenGL ES / EGL · SpeechRecognizer · MediaStore · Window 亮度"]
    end

    L1 -->|"import 调用"| L2
    L1 -->|"MethodChannel / EventChannel / PlatformView"| L3
    L3 --> L4
```

**读图提示（一句话一层）**

1. **最上面是「脸」**：Flutter 界面层（`apps/mobile`）——用户看到的文稿页、编辑页、拍摄页、全屏提词台、设置页。
2. **中间是「脑」**：纯 Dart 引擎（`packages/cue_engine`）——跟读匹配、跟读状态机、文本索引、弹簧物理、智能断行、美颜参数、AI 接口、权益接口。零 Flutter、零平台依赖，iOS 和 Android 共用同一份。
3. **下面是「手和眼」**：原生插件（`packages/cueline_native`）——相机、麦克风、美颜 GPU、录制、拍照、语音识别；iOS 复用参照版 Swift，Android 用 Kotlin 新写，两端用**同一套通道协议**。
4. **最底下是平台能力**：iOS 的 AVFoundation / Metal / SFSpeechRecognizer；Android 的 CameraX / OpenGL ES / SpeechRecognizer / MediaStore。

> 参照版（iOS 原生）是另一套：`CueLine/` 的 SwiftUI 界面直接调 `CueCore/`（Swift 引擎）和 AVFoundation / Metal / SFSpeechRecognizer。它不删，当「标准答案」。

### 2.4 一次「语音跟读」的数据流（Mermaid）

```mermaid
flowchart LR
    S1["1 麦克风"] --> S2["2 原生语音识别<br/>iOS SFSpeechRecognizer 端侧<br/>Android SpeechRecognizer"]
    S2 --> S3["3 事件通道<br/>EventChannel cueline/speech_events<br/>ready / cumulative / level / error / final"]
    S3 --> S4["4 Dart 驱动<br/>NativeSpeechDriver<br/>实现 SpeechDriver 接口"]
    S4 --> S5["5 PrompterViewModel<br/>handleCumulative 收到累积文字"]
    S5 --> S6["6 FollowMatcher.follow<br/>拼音键 + 近处精确 → 模糊 LCS → 跳段<br/>返回新游标 token 下标"]
    S6 --> S7["7 FollowEngine.setCursor<br/>游标状态：等待中 / 跟随中 / 已读完"]
    S7 --> S8["8 Ticker 每帧 60/120Hz<br/>ScrollPhysics 临界阻尼弹簧 → offset"]
    S8 --> S9["9 提词画布滚动<br/>CustomPainter 只画可见行<br/>阅读行 = lineOfToken[cursor] 高亮"]
```

**逐步解释（每一步对应真实文件）**

| 步 | 环节 | 做了什么 | 对应文件 |
|---|---|---|---|
| 1 | 麦克风 | 采集你说的声音 | iOS：AVAudioEngine 采集（SFSpeechRecognizer 端侧）；Android：系统 SpeechRecognizer 自带麦克风 |
| 2 | 原生语音识别 | iOS：SFSpeechRecognizer 端侧；Android：系统 SpeechRecognizer。得到「累积转写」文字 | `packages/cueline_native/ios/.../SpeechBackend.swift`；`packages/cueline_native/android/.../SpeechController.kt` |
| 3 | 事件通道 | 原生「主动汇报」：ready（就绪）/ cumulative（累积文字）/ level（音量）/ error / final | EventChannel `cueline/speech_events` |
| 4 | Dart 驱动 | 把事件映射成统一接口回调；`start` 带 locale zh-CN + 稿件词表 contextualStrings | `apps/mobile/lib/prompter/native_speech_driver.dart`、`speech_driver.dart` |
| 5 | ViewModel | `handleCumulative(text)`：收到识别到的累积文字 | `apps/mobile/lib/prompter/prompter_view_model.dart` |
| 6 | 跟读匹配 | 只看识别尾部几个字；稿件侧和识别侧都用同一个分词器 + 拼音键；三步：近处精确 → 模糊 LCS → 跳段 | `packages/cue_engine/lib/src/follow_matcher.dart` |
| 7 | 引擎状态 | 新游标喂给 `FollowEngine.setCursor`；状态只有「等待中 / 跟随中 / 已读完」 | `packages/cue_engine/lib/src/follow_engine.dart` |
| 8 | 每帧滚动 | Ticker 60/120Hz：同步渲染签名（变了才推）→ 物理迭代 → 写画布 offset；弹簧追「连续目标」 | `scroll_physics.dart` + VM 的 `tick()` |
| 9 | 提词画布 | 只画可见行、局部重绘；米金锚点条、已读灰、未读白、阅读行黑、上下渐隐；锚点 56% | `apps/mobile/lib/prompter/prompter_canvas.dart` |

**顺带记住三个口径**

- **游标 = token 下标**（中文逐字 1 token、英文整词 1 token、数字逐位 1 token）；**阅读行 = `lineOfToken[cursor]`**（游标所指 token 所在行，不是 cursor−1）。
- **锚点 56%**：跟读时当前行固定在框内 56% 处；`offset = 0` 时第一行就在锚点，`maxOffset` 时最后一行也在锚点（上、下都留白）。
- **手动接管**：用户拖动 → 暂停自动跟随 → 松手后按「锚点反推行号」→ `engine.takeover(行首 token)` → 弹簧追上去。

### 2.5 什么叫「做对了」：8 条验收口径 + 补充体验条款

**8 条验收口径（工作手册第 2 节，一字不动）**

- [ ] 导入稿件后直接进入跟读
- [ ] 正常语速连续朗读：当前行始终跟随，无肉眼可见滞后
- [ ] 中途穿插即兴字句（1~20 字）：原地等待，不抢跑不乱跳；说回原稿紧跟续接
- [ ] 停顿 2~5 秒：文本停住，恢复后继续
- [ ] 跳过一句/一段：重锚定到后续位置
- [ ] 读错一个词/同音字：不错位
- [ ] 观点重复的同义句：不来回抖动
- [ ] 滚动丝滑：无跳变无抽搐

**补充体验条款（对标 QCam）**：跟读时当前行固定在框中部（锚点）；拖动手感跟手 + 惯性；上下双向渐隐。

---

## 3. 专业名词表（面向新手）

> 读法：每组一张表，三列——**术语（英文）｜大白话解释（可打比方）｜在 CueLine 里用在哪 / 为什么重要**。
> 共 53 个词，分 5 组；第 3.6 节再给出「直播必讲 10 个核心词」小卡片。

### 3.1 路线与角色（10 个）

| # | 术语（英文） | 大白话解释 | 在 CueLine 里用在哪 / 为什么重要 |
|---|---|---|---|
| 1 | 原生 App（Native App） | 用手机系统自己的「官方语言」写的 App：iOS 用 Swift、Android 用 Kotlin。像本地人说本地话，最贴系统、最快，但两个平台得各写一套 | CueLine 的 iOS 原生版（`CueLine/` + `CueCore/`）就是原生 App，版本 V0.0.049，现在是「参照版」 |
| 2 | 跨平台（Cross-platform） | 写一套代码，iOS 和 Android 都能跑。像写一份通用剧本，两个剧组都能拍 | 2026-12-27 拍板：走「Flutter 跨平台 + Dart 引擎 + 原生插件」；一套 Dart 界面 + 业务逻辑覆盖 iOS + Android |
| 3 | Flutter | Google 开源的跨平台界面框架，用 Dart 写，界面自己画（Skia / Impeller）。同一份代码编出 iOS、Android 两个 App | 跨平台版 App 在 `apps/mobile/`；选它因为自绘能力强（提词画布、五键工具栏、面板全是自绘），生态与 AI 协作资料最多 |
| 4 | Dart | Flutter 用的编程语言；也能单独跑命令行程序和测试 | `packages/cue_engine/` 是纯 Dart 核心引擎（零 Flutter 依赖）；`apps/mobile/` 界面也是 Dart |
| 5 | Swift | 苹果官方开发语言（iOS / macOS） | 参照版引擎 CueCore（1,202 行、8 模块、81 条测试）与 iOS App 都是 Swift；M4 的 iOS 插件直接复用参照版 Swift |
| 6 | Kotlin | Google 推荐的 Android 开发语言 | M4 的 Android 原生插件全用 Kotlin 新写：CameraX 相机、GLES 美颜、系统 SpeechRecognizer |
| 7 | 参照版（V0.0.049） | 一个已经跑通、冻结新功能（只修 bug）的「标准答案」版本，专门用来对照 | iOS 原生版 V0.0.049 冻结作参照版：界面截图对照、行为对照、对拍向量来源；M5 达到 parity 前不删 |
| 8 | 里程碑 M0–M5 | 把平台重构切成 6 段，每段有明确验收门槛，做完才打勾 | M0 评估定案（已完成）→ M1 工具链 + 空壳（已完成）→ M2 引擎移植 + 对拍（已完成）→ M3 界面复刻（已完成）→ M4 原生插件（**代码完成 · 待真机验收**）→ M5 真机验收 & 切换（未开始） |
| 9 | parity（对齐） | 英文「对等」。指新版本和参照版「对得上、一样能用」 | M5 的验收目标：把 J1–J17 / Library / CueLine 用例迁到跨平台版，真机对照一致、Android 可用，「达到 parity 后 iOS 切到跨平台版」 |
| 10 | 鸿蒙预留 | 鸿蒙（HarmonyOS）本轮不做，但架构上给以后留好接口，不把路堵死 | 引擎纯 Dart 无平台依赖；平台能力按接口抽象；算法规范 / 参数两端共享 → 以后要上鸿蒙只换外壳与插件 |

### 3.2 界面与状态（8 个）

| # | 术语（英文） | 大白话解释 | 在 CueLine 里用在哪 / 为什么重要 |
|---|---|---|---|
| 11 | Widget | Flutter 界面的基本积木：按钮、文字、图片、布局都是 Widget；整个页面就是一棵 Widget 树 | 文稿页、编辑页、拍摄页、设置页的每个部件都是 Widget；配色与尺寸在 `apps/mobile/lib/app/theme.dart`（CueLineColors / RootChrome / ScreenInsets） |
| 12 | 状态（State） | 界面「此刻的情况」：录没录、游标在哪、面板开没开。状态一变，界面跟着重画 | 跨平台版把页面状态集中在 ViewModel（`ChangeNotifier`）里：`isRunning`、录音状态、面板开关等；界面监听变化重建 |
| 13 | ViewModel | 页面背后的「大脑 / 调度员」：把状态、规则、计算放在一起，界面只负责显示 | `apps/mobile/lib/prompter/prompter_view_model.dart`：iOS PrompterViewModel 的 Dart 移植（1,068 行），管布局 / 排版 / 跟读 / 弹簧 / 自动滚动 / 跳转 / 提词台；算法在 `cue_engine` |
| 14 | 画布 / 渲染 | 屏幕上把文字「画出来」的那块区域和过程；画布只画看得见的行，滚动时重画视口 | `prompter_canvas.dart`：只画可见行、局部重绘；米金锚点条、已读灰 / 未读白 / 阅读行黑、上下渐隐（0.075 / 0.80）；Flutter 版滚动用 `ListView` + `BouncingScrollPhysics` |
| 15 | Ticker 帧驱动 | 让界面像电影一样一帧一帧推进：屏幕每刷新一次（60 或 120 次 / 秒）就通知一次 | iOS 参照版用 CADisplayLink，Flutter 版 VM 用 Ticker（60/120Hz 垂直同步、空闲自动停）；每帧只做三件事：同步渲染签名 → 物理迭代 → 写画布 offset |
| 16 | 自绘（CustomPaint） | 不用系统现成的按钮 / 输入框，自己用「画笔」把文字和装饰一笔一笔画出来 | Flutter 版用 `CustomPainter` + `TextPainter` 缓存画提词画布；iOS 参照版是 UIScrollView + CoreText 绘制层。自绘才控得住 60fps 的丝滑 |
| 17 | 沉浸式全屏 | 把系统状态栏、底栏藏起来，内容铺满整块屏幕 | 「全屏提词台」：黑底大字 + 橙点 + 收起钮 + 亮度滑杆；进入时隐藏底栏、停相机，退出后恢复预览；Android 首次进全屏弹系统 "Viewing full screen" 提示，点 Got it 正常 |
| 18 | 安全区（Safe Area） | 屏幕里会被刘海、灵动岛、底部横条挡住的那一圈；内容要避开 | `ScreenInsets.top/bottom` 读 `MediaQuery.viewPadding`（读不到时 fallback 44 / 34）；Android 隐藏状态栏时顶部用 fallback 44pt |

### 3.3 引擎与算法（11 个）

| # | 术语（英文） | 大白话解释 | 在 CueLine 里用在哪 / 为什么重要 |
|---|---|---|---|
| 19 | 核心引擎（cue_engine） | 把「跟读、滚动、断行」这些纯脑力活单独打成一包，不带界面——像一台只有运算核心的发动机 | `packages/cue_engine/`（纯 Dart，零 Flutter 依赖，M2）：与 CueCore 一一对应的模块 + 2 张生成表；`dart test` 81/81 |
| 20 | 分词 / 拼音键（token / phonetic key） | 把稿子切成一枚枚「词元」（token）：中文逐字、英文整词、数字逐位；再把每个词元变成「读音键」（去声调拼音，zh / ch / sh 折叠）。像把句子变成一串只有读音的乐高块——「是 / 事」同音，所以读错同音字不错位 | `text_normalizer.dart`（全角→半角、繁转简、小写、独立数字转中文、去标点）、`phonetic_key.dart`、`script_index.dart`；稿件侧与识别侧用**同一个分词器**，下标口径统一 |
| 21 | 繁转简 | 把繁体字先转成简体再匹配，避免「讀 / 读」对不上 | `t2s_data.dart`：扫描 0x20–0xFFFF 共 63,456 个字符得到 3,074 个变化，逐字映射、无多字映射；与 Swift 版用同一套 macOS 系统变换逐字生成 |
| 22 | 跟读匹配（FollowMatcher） | 拿「识别听到的尾部几个字」和「稿子游标附近」对一对，算出游标往前走多少。三步：近处精确 → 前方模糊（LCS 最长公共子序列，容忍漏字多字）→ 跳段找回（连续 8 字对上且只出现一次）；只进不退 | `follow_matcher.dart`（默认：近处窗口 12、连续 3 字精确；模糊窗口 16、相似度 ≥0.8；跳段 8 字）。「插话原地等待」是隐式的：对不上时三步都不命中，游标原地不动 |
| 23 | 游标（cursor） | 一个数字，表示「已经念完第几个词元」。游标指向的词元所在行就是「阅读行」，会被高亮 | 引擎 / 滚动 / 画布共用同一个 token 下标；阅读行 = `lineOfToken[cursor]`（游标所指 token 所在行，不是 cursor−1）；跟读与手动拖拽接管（takeover）都围绕它 |
| 24 | 窄窗口对齐 | 只在当前游标附近一小段窗口里找匹配，不全文乱搜；读到哪跟到哪，即兴加字原地等 | 早期教训：全文对齐 `consumeFull` 会被「如果」「大家」这类常见词把游标一口气弹到稿子中后段 → V0.0.024 起改为「SFSpeechRecognizer + 窄窗口增量对齐」，现在是 FollowMatcher 的「拼音键 + 局部匹配 + 单调前进 + 跳段」 |
| 25 | 断行 | 决定一行放几个字、在哪换行。按标点「气口」切：短意群合并、超长句均衡切（约 7–11 字 / 行） | `smart_line_break.dart`（12 条测试）：14 字切 8+6、15 字 8+7、22 字 11+11；Options(maxUnits 11, minUnits 4)；手打换行是硬边界；字号放不下时按宽度兜底；开关默认开（`autoLineBreak`） |
| 26 | 弹簧物理 | 滚动不是「瞬移」，而是像装了弹簧：每帧算一次位置，平滑追上去，不抖不抽 | `scroll_physics.dart`：临界阻尼弹簧 FollowSpring 的精确解 + 连续目标 / 锚点 / 行反推 ScrollTarget（10 条测试）；「滚动柔缓度」换算 `omega = clamp(2.6 / feather, 6, 36)`（0.13 → 20）；锚点 56% |
| 27 | 单元测试（unit test） | 给代码写「小考卷」：每条测试给一个输入、断言一个输出，跑一遍全绿才算数 | CueCore 81 条（Swift）；`cue_engine` 81 条（Dart）；`apps/mobile` 86 条（Flutter）；「改引擎必跑测试，全绿才准交付」 |
| 28 | 对拍（golden） | 让「参照版的真实实现」当标准答案：先用它跑出一份结果（JSON），新代码逐项比一样——像新老两位会计对着同一本账，一分不差 | `tool/golden_dump/main.swift` 用 CueCore Swift 真实实现生成 `test/golden/cuecore_golden.json`（233KB：归一化 20、拼音 534 字、分词 23 份稿、follow 220 用例 × 全部游标（>5000 次调用）、断行 108 组、肤色网格 1331 格、弹簧轨迹 9 条等）；Dart `golden_test.dart` 13 条逐项比对 |
| 29 | 契约测试（contract test） | 不测某个算法，测「几处代码之间的约定」有没有被破坏（比如按钮必须接真动作、语音后端必须按约定回调） | 参照版 12 条 `AppLayerContractTests`：8 条在 Flutter 里行为等价重写（A2 / A4 / A5 / A6 / A9–A12）；4 条属 iOS 原生语音后端源码契约（A1 音量节流、A3 下载进度、A7 麦克风 tap 日志、A8 音频会话模式），M4 改为对插件 Swift 源码断言 |

### 3.4 原生与媒体（11 个）

| # | 术语（英文） | 大白话解释 | 在 CueLine 里用在哪 / 为什么重要 |
|---|---|---|---|
| 30 | AVFoundation | 苹果的音视频框架：管相机、麦克风、录制、播放 | iOS 参照版与 M4 插件：采集（AVCaptureVideoDataOutput + AVCaptureAudioDataOutput）→ 滤镜 → 预览（AVSampleBufferDisplayLayer）/ 录制（AVAssetWriter）/ 拍照（最新滤镜帧） |
| 31 | Metal | 苹果的 GPU 加速图形接口，让美颜这种「每个像素都要算」的活飞快 | `BeautyMetalKernel.swift` 两趟融合内核（运行时编译 MSL）：默认档 30/15/20 在 iPhone 15 Pro Max 上平均 3.29 ms/帧 @1080p、p95 3.5–7.4ms、零丢帧；原 Core Image 链 12–13ms/帧 保留作回退 |
| 32 | CameraX | Google 官方的 Android 相机库（Jetpack 家族），把「打开相机、预览、录像、拍照」包成简单接口 | Android 插件用 CameraX 1.4.1：Preview + VideoCapture（Recorder，支持暂停 / 继续）+ ImageCapture；画质按 `Recorder.getVideoCapabilities().getSupportedQualities(SDR)` 选（模拟器前置只有 HD） |
| 33 | OpenGL ES / EGL / 着色器（shader） | 手机上画图像 / 3D 的通用图形接口（安卓常用）；EGL 负责把图层接到屏幕或录像表面；着色器是跑在 GPU 上的「逐像素小函数」 | Android 美颜自写 `BeautyEffectProcessor`：EGL14 + GLES20 + SurfaceTexture(OES) + 片元着色器：磨皮 = mix(原图, 3×3 均值, 0.75 × smooth)、清晰 = 原图 + (原 − 模糊) × 1.6 × clear、美白 = 原图 × (1 + 0.30 × bright) |
| 34 | SurfaceProcessor / CameraEffect | CameraX 提供的「相机帧送出去之前插一手」的接口：每帧先经过你的处理，再给预览 / 录像 / 拍照 | 自写 `BeautyEffect(CameraEffect, SurfaceProcessor)`：一条 GLES 管线同时供 PREVIEW / VIDEO_CAPTURE / IMAGE_CAPTURE（ONE_FOR_ALL_TARGETS）；绑定失败自动退回「无效果」，不崩 |
| 35 | SFSpeechRecognizer | 苹果系统自带的语音识别器，可要求端侧（requiresOnDeviceRecognition）在手机上本地识别 | iOS 参照版与 M4 插件都用它（`SpeechBackend.swift`）；回调口径：ready / cumulative（累积转写）/ level（音量）/ error / final |
| 36 | SpeechRecognizer | Android 系统自带的语音识别接口；能力因机型而异，离线识别要系统装好对应语言包 | Android 插件 `SpeechController.kt`：onReadyForSpeech→ready、onPartialResults→cumulative、onRmsChanged→level、onResults / NO_MATCH / SPEECH_TIMEOUT→final、其他→error；EXTRA_PREFER_OFFLINE 离线优先；API 33 加 EXTRA_BIASING_STRINGS 词表 |
| 37 | 端侧识别（on-device recognition） | 语音识别在手机本地完成，不上传云端——隐私好、断网也能用 | 产品承诺「全程本地运行、零上传」；iOS 用 requiresOnDeviceRecognition + 隐私文案「音频不会上传到任何服务器」；Android 用离线优先 |
| 38 | 词表（contextualStrings） | 提前告诉识别器「这篇稿子会出现这些专有名词」，让它别把「CueLine」听成别的 | iOS SFSpeechRecognizer 的 contextualStrings（对应 iOS 版 biasVocabulary）；Android API 33 的 EXTRA_BIASING_STRINGS；M4 的 VM 把稿件词表经 `SpeechDriverFactory(contextualStrings:)` 传进去 |
| 39 | MediaStore | Android 的「公共相册 / 媒体库」登记处：文件登记进去，系统相册里就能看到 | Android 录像 → `Movies/CueLine/CueLine_*.mp4`，照片 → `Pictures/CueLine/CueLine_*.jpg`（AVD 实测视频 720×1280 H.264 + AMR-NB 18.087s；照片 1440×1920） |
| 40 | 运行时权限（runtime permission） | 用到相机、麦克风、相册这些隐私能力时，App 当场弹窗问用户「给不给」 | iOS 走系统弹窗，Info.plist 写了 4 条文案（相机 / 麦克风 / 相册写入 / 语音识别）；Android 在 Manifest 声明 CAMERA / RECORD_AUDIO，请求用「串行队列」——同一时刻只受理一个请求 |

### 3.5 通道与工程工具（13 个）

| # | 术语（英文） | 大白话解释 | 在 CueLine 里用在哪 / 为什么重要 |
|---|---|---|---|
| 41 | MethodChannel / EventChannel | Flutter（Dart）和原生（Swift / Kotlin）之间传话的两条电话线：MethodChannel 是「一问一答」（调方法），EventChannel 是「原生主动汇报」（推事件流） | 通道名两端一致：`cueline/camera`（ping / getState / configure / stop / resume / startRecording / stopRecording / togglePause / capturePhoto / setBeauty）、`cueline/camera_events`（state / photoSaved）、`cueline/speech`（ping / start / stop）、`cueline/speech_events`（ready / cumulative / level / error / final）、`cueline/display`（get / setBrightness） |
| 42 | 平台视图（PlatformView） | 把原生的一小块画面（比如相机预览）嵌进 Flutter 页面：iOS 叫 UiKitView，Android 叫 AndroidView | `CueLineCameraPreview` 对应平台视图 `cueline/camera_preview`：iOS 用 AVSampleBufferDisplayLayer（只翻显示层做镜像），Android 用 PreviewView（COMPATIBLE）；拍摄页上还叠了压暗 0.22 |
| 43 | SPM / CocoaPods | iOS 打包 / 管依赖的两个工具：SPM 是苹果官方的 Swift Package；CocoaPods 是老牌依赖管理 | iOS 插件是一份 Swift Package（`Package.swift`，`.iOS('17.0')`），同时带 `cueline_native.podspec` 兼容 CocoaPods（CocoaPods 1.17）；Runner 部署目标因此从 15.0 升到 17.0 |
| 44 | Gradle / AGP | Android 的「施工队」：Gradle 把源码编成 APK；AGP（Android Gradle Plugin）是 Android 专用插件 | 踩坑：Gradle 9.5 要求 `plugins {}` 块前面不能有任何语句；插件用 AGP 9 库 + CameraX 1.4.1 |
| 45 | APK | Android 的安装包文件，`adb install` 或点一下就能装到手机上 | `flutter build apk --debug` 的产物在 `apps/mobile/build/app/outputs/flutter-apk/app-debug.apk`（M1 空壳时 158MB） |
| 46 | 签名 / 证书 | 证明「这个 App 是我打的包、没被改过」的电子印章；没有它手机不让装 | iOS 参照版用个人团队 `7BAF5RL593`、Bundle `com.cueline.p7baf5rl593`（免费签名 7 天到期要重装）；Android debug 包用调试签名；上架前还要正式签名 |
| 47 | 模拟器 vs 真机 | 模拟器是电脑上仿出来的手机（iOS 模拟器 / Android AVD），方便、能截图；但没有真摄像头、真麦克风、真厂商系统 | 踩坑 #12「模拟器 ≠ 真机」：模拟器过不等于真机行。M4 的 iOS 模拟器没有相机 → 显示「相机不可用」；真机验收才是 M4 的门槛 |
| 48 | ADB | Android Debug Bridge，电脑和安卓手机之间的「对讲机」：列设备、装包、截屏、看日志 | 带练常用：`adb devices`（看设备）、`adb install -r app-debug.apk`（装包）、`adb shell am start -n com.cueline.cueline/.MainActivity`（启动）、`adb exec-out screencap -p > shot.png`（截屏）、`adb emu kill`（关模拟器） |
| 49 | Git 提交 / 推送（commit / push） | 提交 = 在本地给当前改动拍一张快照；推送 = 把快照上传到 GitHub | 规矩：提交只在本地做，要推送 GitHub 先问用户；每个里程碑收尾提交（如 M2 收尾「提交并推送 GitHub main」）；收工前核对 git status 与工作记录一致 |
| 50 | 降级回退（fallback） | 当「更好的方案」不可用时，自动退回一个「能用的方案」，不让功能挂掉 | 三处真实例子：iOS Metal 内核失败 → 退回 Core Image 链（12–13ms）；Android 美颜绑定失败 → 自动退回无效果；`NativeBridge.probe()` 探测不到原生插件 → 退回 M3 占位实现 |
| 51 | 失败上限保护 | 自动重试要有「最多几次」的闸，不能无限重连 | 语音连续启动失败 4 次就停手，显示「语音识别无法启动：请检查麦克风权限与系统语音识别是否可用」；按「本会话是否产出文字」计次（Android 识别器会先 ready 再立刻报错误码 12，若「就绪就清零」会无限重连）；permission-denied 直接停手不重连 |
| 52 | 实时工作记录（devlog） | 边做边写的工程日记：开工先记一行（时间 / 模型 / 目标），每完成一步立刻记（改动文件 + 验证证据 + 结论） | `docs/devlog.md`；铁律「未落盘 = 没做」；卡住或换人时必须留下可接手状态（已完成 / 进行中 / 下一步 / 坑 / 文件清单） |
| 53 | 备份 | 改配置 / 配置环境前，先把原样存一份，改坏了能倒回去 | `~/.zshrc` 改前备份为 `~/.zshrc.bak-cueline-20261227-1315`；AVD 配置改前置摄像头前备份 `config.ini.bak-m4`；改配置文件前先备份并验证 |

### 3.6 直播必讲 10 个核心词（小卡片）

| # | 核心词 | 一句话讲法（直播原话） |
|---|---|---|
| 1 | 语音跟读提词器 | 你念到哪，屏幕上的字就跟到哪；插话它等，跳段它找回。 |
| 2 | Flutter + Dart 跨平台 | 一套界面代码同时跑 iOS 和 Android——这是 M0 比了 4 条路线后拍板的。 |
| 3 | 纯 Dart 引擎 `cue_engine` | 跟读、滚动、断行这些算法独立成一包，81 条测试全过。 |
| 4 | 参照版 V0.0.049 | 已经好用的 iOS 原生版冻结起来，当「标准答案」：截图对照、行为对照、对拍来源。 |
| 5 | 里程碑 M0–M5 | 评估 → 工具链 → 引擎 → 界面 → 原生插件 → 真机验收，一步一步有门槛。 |
| 6 | 跟读匹配 FollowMatcher | 拼音键 + 窄窗口：同音字不错位，常见词不抢跑。 |
| 7 | 对拍 golden | 旧版 Swift 先跑出标准答案 JSON，Dart 版 13 条测试逐项比一样。 |
| 8 | 原生插件 `cueline_native` | 相机 / 美颜 / 语音每端写一份：iOS 复用 Swift，Android 用 CameraX + GLES + 系统识别器。 |
| 9 | 降级回退 | 高级方案挂了自动退回能用的：Metal 失败退 Core Image、美颜绑定失败退无效果、没插件退占位。 |
| 10 | 模拟器 ≠ 真机 | 模拟器过了不算完——M4 现在是「代码完成、模拟器通过、待真机验收」。 |

---

## 4. 整个步骤与流程

### 4.1 总流程图（Mermaid）

```mermaid
flowchart TD
    R["需求：语音跟读提词器<br/>对标 QCam · 8 条验收口径"] --> M0["M0 平台路线评估 · 已完成 2026-12-27<br/>docs/平台路线评估.md<br/>四方案对比 → Flutter + Dart 引擎 + 原生插件"]
    M0 --> M1["M1 工具链 + 空壳工程 · 已完成 2026-12-27 下午<br/>Flutter 3.50.1 · Android SDK 36 · AVD CueLine_API36<br/>apps/mobile 双模拟器跑通"]
    M1 --> M2["M2 核心引擎移植 + 对拍 · 已完成 2026-12-27 傍晚<br/>packages/cue_engine 纯 Dart<br/>dart test 81/81（68 移植 + 13 对拍）"]
    M2 --> M3["M3 界面复刻 · 已完成 2026-12-27 晚<br/>apps/mobile 全套界面接 cue_engine<br/>flutter test 76/76 · 双模拟器跑图对照"]
    M3 --> M4["M4 原生插件 · 代码完成 2026-12-27 晚 · 待真机验收<br/>packages/cueline_native<br/>flutter test 86/86 · 模拟器实测通过"]
    M4 --> M5["M5 真机验收 & 切换 · 未开始<br/>iOS 真机 + Android 真机<br/>parity 后 iOS 切跨平台版"]
    M5 --> POST["上线迭代<br/>美颜 V2 · 自动剪辑 · 商业化 · AI 1.0"]
```

**里程碑状态一览**

| 阶段 | 日期 | 状态 | 一句话成果 | 关键数字 |
|---|---|---|---|---|
| M0 平台路线评估 | 2026-12-27 | 已完成 | 四方案对比 → 拍板 Flutter 路线 | `docs/平台路线评估.md`；Git 提交 `7749404` |
| M1 工具链 + 空壳工程 | 2026-12-27 下午 | 已完成 | 装齐 Flutter / Android 工具链，空壳双模拟器跑通 | Flutter 3.50.1；Android SDK 36；AVD `CueLine_API36` |
| M2 核心引擎移植 + 对拍 | 2026-12-27 傍晚 | 已完成 | CueCore → `packages/cue_engine` | `dart test` 81/81（68 + 13） |
| M3 界面复刻 | 2026-12-27 晚 | 已完成 | Flutter 全套界面接上引擎 | `flutter test` 76/76；双模拟器 12 场景跑图 |
| M4 原生插件 | 2026-12-27 晚 | **代码完成 · 待真机验收** | iOS 复用 Swift + Android 新写；Dart 接线 | `flutter test` 86/86；模拟器实测通过 |
| M5 真机验收 & 切换 | — | 未开始 | 真机三套用例全过、Android 可用后切换 | 计划 2–3 天 |

> 注：平台路线评估粗估「3–4 周」，实际 M0–M4 集中在 2026-12-27 一天内由 AI 协作完成（M4 待真机验收）。

### 4.2 知识地图（Mermaid mindmap）

```mermaid
mindmap
  root((CueLine 工程))
    产品
      语音跟读提词器
      iOS 与 Android
      本地运行零上传
      8 条验收口径
    架构
      Flutter 界面 apps/mobile
      纯 Dart 引擎 packages/cue_engine
      原生插件 packages/cueline_native
      iOS 平台能力
      Android 平台能力
      鸿蒙预留
    里程碑
      M0 路线评估
      M1 工具链空壳
      M2 引擎移植对拍
      M3 界面复刻
      M4 原生插件
      M5 真机验收切换
    质量保证
      单元测试
      对拍 golden
      契约测试
      模拟器跑图
      真机验收
    工程习惯
      先评估再动手
      参照版对照
      接口占位
      降级回退
      失败上限
      权限排队
      改配置先备份
      实时落盘 devlog
      里程碑不混版本号
```

### 4.3 通用版：做一个手机 App 的标准工程流程

| 标准步骤 | 一句话说清 | CueLine 里对应什么 |
|---|---|---|
| 1 需求 | 想清楚给谁用、解决什么问题、什么叫「做对了」 | 北极星「对齐 QCam 智能跟读」；`PRD.md`；`docs/qcam-对标笔记.md` + 参考截图；8 条验收口径 |
| 2 评估选型 | 比方案、算成本、定路线，再动手 | M0：`docs/平台路线评估.md`——Flutter / KMP + Compose / 双原生 / React Native 四方案 9 个维度对比；粗估 3–4 周；风险与应对；鸿蒙预留 |
| 3 原型 / 设计 | 先把界面和交互想明白，再写代码 | `docs/设计-第三轮界面改版.md` v4 + 可点 HTML 视觉版；抖音美颜采集报告 + 38 张截图；`docs/美颜V1-实现方案.md`（先预研再动手） |
| 4 开发 | 按里程碑一小段一小段做，每段可验证 | M1 工具链 + 空壳 → M2 引擎 → M3 界面 → M4 原生插件；参照版经历过 Phase 1–4（丝滑引擎 → QCam 对齐界面 → 跟读正确性 → 设置 / 清理 / 稳定） |
| 5 测试 | 单元测试 / 对拍 / 契约 / 模拟器跑图 / 真机 UI 测试 | CueCore 81；`cue_engine` 81/81；`apps/mobile` 86/86；iOS 模拟器 10 场景 + Android 2 场景；真机 DeviceReview 18/18、CueLineUITests 9/9、LibraryUITests 6/6 |
| 6 验收 | 按写好的标准逐条确认，未过不打勾 | 8 条验收口径（真机实测）；每个里程碑的验收门槛（M4 门槛 = 真机一致） |
| 7 发布 | 打包、签名、上架，版本号与更新日志同步 | 上架尚未做；版本号规则 0.0.0xx 递增、每次交付 +0.001；CHANGELOG + UpdateLog + project.yml 三处同步；签名（个人团队 `7BAF5RL593`，免费签名 7 天到期） |
| 8 迭代 | 上线后上新功能、做商业化 | 美颜 V2、自动剪辑、商业化（订阅制）、AI 1.0、Phase 5 验收基建 |

### 4.4 前史：iOS 参照版怎么走到 V0.0.049

| 时间 | 阶段 | 一句话 |
|---|---|---|
| 2026-12-25 | 脚手架 → V0.0.028 | 起项目、写引擎、真机联调（「端到端验证闭环 + 算法三修」） |
| 2026-12-26 | Phase 0 整理 | 归档旧文档、重写工作手册、做 QCam 对标笔记 + 参考截图 |
| 2026-12-26 | Phase 1 丝滑引擎 | 根治「不丝滑」：30fps Timer + SwiftUI 每帧重算 + 目标按行跳 + 拖动手势无惯性 → 换 UIScrollView + CoreText + CADisplayLink + 临界阻尼弹簧 + 连续目标 |
| 2026-12-26 | Phase 2 QCam 对齐界面 | 毛玻璃提词浮窗、顶部状态行、工具条、三组面板、全屏提词台 |
| 2026-12-26 | Phase 3 跟读正确性 | token 下标统一（英文整词 / 数字逐位）；重连不把游标拉回开头；跳转 8 秒保持期 |
| 2026-12-26 | Phase 4 设置 / 清理 / 稳定 | 设置接线、删死代码、音频会话泄漏、语音启动失败上限 4 次、录制暂停计时 |
| 2026-12-26 | V0.0.045 → V0.0.049 | 锚点留白、智能自动断行、提词台 / 倒计时 / 第三轮界面改版、美颜 V1（Metal 3.29ms/帧）、默认启动页改「拍摄」 |
| 2026-12-27 | 平台重构 M0 → M4 | Flutter 跨平台：评估 → 工具链 → 引擎 → 界面 → 原生插件（待真机验收） |

**一条必须记住的历史教训**：早期「全文对齐 `consumeFull`」会被「如果」「大家」这种常见词把游标一口气弹到稿子中后段 → 换成「SFSpeechRecognizer + 窄窗口增量对齐」；后来又用 token 域统一了下标口径。

---

### 4.5 M0 平台路线评估（2026-12-27 · 已完成）

**目标**

回答 6 个问题：要不要改架构？选哪个框架？核心算法怎么办？相机 / 美颜 / 语音怎么办？鸿蒙怎么办？多久？

**做了什么（产出物）**

- 新增 `docs/平台路线评估.md`：
  - **四方案对比矩阵**：Flutter（Dart）/ Kotlin Multiplatform + Compose / 双原生（iOS Swift + Android Kotlin）/ React Native（TS / JS），比 9 个维度（一套代码、自绘 / 60fps、相机录制美颜、端侧语音、CueCore 复用、iOS Swift 复用、鸿蒙准备、开发速度 / AI 协作、主要风险）。
  - **结论**：Flutter 跨平台（界面 + 业务逻辑一套跑两端）+ 把 CueCore 移植成纯 Dart 引擎包 + 相机 / 语音 / 美颜用各平台原生插件（iOS 复用现有 Swift，Android 新写）。
  - **资产盘点**：CueCore 1,202 行 / 81 条测试；iOS App 约 6,000 行 Swift；UITests 约 2,540 行。
  - **可共享 / 必须原生重写清单**、**迁移计划 M0–M5**（粗估 3–4 周）、**风险与应对**、**鸿蒙预留**。
  - **策略**：iOS 原生版 V0.0.049 冻结新功能、只修阻塞性 bug，保留作「参照版」。
- 同步更新：`docs/待办.md` v6、`工作手册.md` v4.8、`README.md`、`docs/devlog.md`；提交 `7749404`。

**怎么验证（证据数字）**

- 用户拍板：「按主控推荐来」。
- 文档落盘：`docs/平台路线评估.md`（190 行）；`docs/待办.md` v6 新增「平台重构」主线。
- 现有资产数字对上：CueCore 1,202 行 = FollowMatcher 95 + FollowEngine 138 + ScriptIndex 263 + ScrollPhysics 113 + SmartLineBreak 313 + ScriptAssistant 92 + Entitlements 30 + BeautyTuning 158。
- 本轮「只做文档与评估，未安装任何工具链、未改产品代码」（devlog 12:29）。

**工程思维要点 + 真实踩坑**

- **先评估再动手**：把 4 条路摆在一张表里比，而不是拍脑袋选；评估阶段一行产品代码都不改。
- **现在改代价最小**：V0.0.049 只有「一个 iOS 外壳 + 引擎」，越往后（美颜 V2、自动剪辑、商业化做完后）越贵。
- **双原生体验最好但工作量翻倍、最慢；RN 在「实时相机 + 滤镜 + 60fps 自绘」上不占优；KMP 偏工程团队、iOS 端不可控点较多**——所以选 Flutter。
- 踩坑（前车之鉴）：早前文档里把手册版本 v4.7 误当成软件版本号 → 用户纠正「手册版本按我节奏走」→ 从此**文档编号与 App 版本号分开记**（后来演变成「里程碑不混版本号」）。
- 风险如实写：Android 端侧中文语音识别是最大风险 → 预留「系统识别器 → 不行换 sherpa-onnx」两条路。

---

### 4.6 M1 工具链 + 空壳工程（2026-12-27 下午 · 已完成）

**目标**

把跨平台工具链装齐，让一个「什么功能都没有」的空壳 Flutter App 在 iOS 模拟器 + Android 模拟器都能打开——先证明「路能走通」，再写业务。

**做了什么（产出物）**

- 安装：Homebrew cask `flutter` → **Flutter 3.50.1**（`/opt/homebrew/share/flutter`，链接 `/opt/homebrew/bin/flutter`、`dart`）；`cocoapods` 1.17.0；`android-commandlinetools`（SDK 根 `/opt/homebrew/share/android-commandlinetools`）；`android-studio`；`openjdk@17`（brew formula）。
- Android SDK 组件：platform-tools 37.0.3、emulator 37.3.10、platforms/android-36、build-tools 36.0.0、system-images/android-36/google_apis/arm64-v8a（4.3GB）、NDK 28.2.13676358（首次 Gradle 构建自动装）。
- 环境变量：`~/.zshrc` 先备份为 `~/.zshrc.bak-cueline-20261227-1315`，再追加 `JAVA_HOME=/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home`、`ANDROID_HOME=/opt/homebrew/share/android-commandlinetools`、PATH（platform-tools、emulator）。
- AVD：`CueLine_API36`（pixel_8 规格，Android 16，google_apis arm64-v8a）。
- 空壳工程：`flutter create --org com.cueline --project-name cueline --platforms ios,android apps/mobile`（62 个文件）。

**怎么验证（证据数字）**

- `flutter doctor`：全 ✓（Flutter 3.50.1 / Android SDK 36.0.0 / Xcode 27.3 / 4 devices / no issues）。
- iOS 模拟器（iPhone 18 Pro）：`flutter build ios --simulator --debug` 64.5s → simctl install / launch → 截图 `/tmp/m1-ios-shell.png`（Flutter Demo Home Page）。
- Android 模拟器（emulator-5554）：`flutter build apk --debug` 首次 510.3s（含 Gradle 9.5、NDK 28 下载）→ adb install / am start → 截图 `/tmp/m1-android-shell.png`（同一页面）。
- 验收后 `adb emu kill` 关闭模拟器。
- 未动：App 版本（仍 V0.0.049）、iOS 原生工程。

**工程思维要点 + 真实踩坑**

- **先把地基焊死，再写一行业务代码**：工具链装完，先用「最小空壳」验证两端都能跑。
- **改配置先备份**：改 `~/.zshrc` 之前先 `cp` 一份 `.bak-cueline-20261227-1315`。
- **耐心是工具链的一部分**：Flutter 下载 2.15GB 约 16 分钟；system-image 4.3GB；首次 Android 构建 510.3s（下载 Gradle 9.5、NDK 28）——不是卡死。
- 踩坑 1：temurin 的 cask 安装要 sudo 密码 → 改用 brew formula 的 `openjdk@17`。
- 踩坑 2：环境变量不写进 `~/.zshrc`，新开终端就找不到 `adb` / `flutter` / `JAVA_HOME`。
- 收尾好习惯：模拟器用完 `adb emu kill` 关掉。

---

### 4.7 M2 核心引擎移植 + 对拍（2026-12-27 傍晚 · 已完成）

**目标**

把 CueCore（Swift，1,202 行、8 模块、81 条测试）逐模块移植成纯 Dart 包 `packages/cue_engine`，并用「对拍」证明 Dart 版和 Swift 版行为一致。

**做了什么（产出物）**

- 新包 `packages/cue_engine/`（纯 Dart，零 Flutter / 零平台依赖）。
- **映射表**（`tool/gen_maps.swift`，用和 Swift 相同的 macOS CoreFoundation 变换逐字生成）：
  - 拼音：`pinyin_data.dart` **27,584 汉字**（U+4E00–9FFF + 3400–4DBF）→ **1,285 读音组**，873 个生僻字按 Swift 同规则兜底 = 原字。
  - 繁转简：`t2s_data.dart` 扫描 0x20–0xFFFF 共 63,456 字符 → **3,074 个变化**，无多字映射。
- **Dart 模块**（与 Swift 一一对应）：`text_normalizer`（全角→半角 / 繁转简 / 小写 / 独立数字逐位转中文 / 去标点）、`phonetic_key`（拼音键 + zh/ch/sh 折叠）、`script_index`（分词 + UTF-16 区间 + 段落）、`follow_matcher`（近处精确 → LCS 模糊 → 跳段唯一命中）、`follow_engine`（状态 / 接管 / 重置 / 诊断）、`scroll_physics`（临界阻尼弹簧精确解 + 连续目标 / 锚点 / 行反推）、`smart_line_break`（0.01 unit 整数运算四步）、`beauty_tuning`（参数映射 + skinWeight + 32³ LUT 用 `Float32List`）、`script_assistant`、`entitlements`。
- **单测移植 68 条**（逐条对应 CueCore XCTest）。
- **对拍**：`tool/golden_dump/main.swift` 与 CueCore 源码同模块编译（未改 CueCore 源码）→ `test/golden/cuecore_golden.json`（233KB）：归一化 20、拼音 534 字、分词 23 份稿（含 raw / key / looseKey / UTF-16 范围 / 段落）、follow 220 用例 × 全部游标（>5000 次调用）、断行 108 组、肤色网格 1331 格 + 参数映射 27 组 + LUT 总和 / 抽样、弹簧轨迹 9 条 + 连续目标 144 + 行反推 120 → Dart `golden_test.dart` 13 条。

**怎么验证（证据数字）**

- `dart test` **81/81**（68 条移植 + 13 条对拍）；`dart analyze` 0 问题。
- CueCore 复核：`swift test --enable-xctest` 81 tests、0 failures（CueCore 源码未改）。
- 口径说明：CueCore 原 81 条 XCTest = 68 条纯逻辑 + 12 条 `AppLayerContractTests`（检查 iOS Swift 源码文本，非纯逻辑，M3 等价重写）+ 1 条 `DumpTests`（只打印，被对拍取代）。
- 未动：app 版本（仍 V0.0.049）、iOS 原生工程、`apps/mobile`。

**工程思维要点 + 真实踩坑**

- **可移植的才移植**：纯逻辑（算法、状态机、物理）可移植；界面和平台能力留在各自平台。
- **用「参照版真实实现」当标准答案**：对拍不是自己跟自己比，而是拿 Swift 真实现跑出来的结果比。
- **口径写清楚，不藏差异**：Swift `Float` → Dart `double`、繁转简逐字映射——都写进 `packages/cue_engine/README.md`「已知的表示差异」。
- 踩坑 1：**对拍首跑 1 条失败**——LUT 总和差 0.00104，超 0.001 容差。原因：Swift Float32 中间运算 vs Dart Float64 累加误差（单点约 1e-7）。处理：总和容差放宽到 0.05（单点仍 1e-6）→ 全过。**不是算法错，是精度差异，要说清再改容差。**
- 踩坑 2：**数字巧合别搞混**——CueCore 81 条里有 12 条是 Swift 源码契约、1 条只打印；Dart 侧 81 = 68 移植 + 13 对拍。两边都叫 81，组成完全不同。

---

### 4.8 M3 界面复刻（2026-12-27 晚 · 已完成）

**目标**

在 `apps/mobile` 用 Flutter 按 V0.0.049 的界面与行为复刻全套界面，接上 `cue_engine`；相机 / 语音先留接口占位（不假装能用）。

**做了什么（产出物）**

- 依赖：`cue_engine`（path）、`shared_preferences`、`file_selector`、`flutter_slidable`、`fast_gbk`；pubspec 版本 `0.0.049+49`；iOS / Android 显示名 CueLine、仅竖屏。
- 界面全套：
  - RootView + 自绘全宽底栏（拍摄 / 文稿 / 设置，默认拍摄，提词台时隐藏）；
  - 文稿页（大标题 + 右上「+」新建 / 导入 + 搜索 + 卡片列表 + 左滑编辑 / 删除 + 长按菜单 + 行尾「▶ 提词」）；
  - 编辑页（取消 / 保存 /「▶ 开始提词」，新建草稿取消即删、空标题→未命名稿件）；
  - 拍摄页（自绘状态行 + 提词浮窗玻璃 + 把手拖拽 + 画布 + 绿色写文稿 + 声波钮 + 五键工具栏 复位 / 美颜 / 录制 / 排版 / 更多 → 更多六格 全屏 / 速度 / 外观 / 匀速 / 结尾 / 收起 → 排版 / 美颜 / 外观 / 速度面板 + 3 秒倒计时浮层）；
  - 全屏提词台（橙点、收起钮、大字号 1.2 行高 8% 边距不改写设置、亮度条、三键工具条 + 声波钮）；
  - 设置页（显示与排版、固定速度、镜像、倒计时分段、版本 V0.0.049 + 31 条更新记录）。
- 引擎接线：`PrompterViewModel` 按 iOS 口径移植（1,068 行：布局 / 排版 / 手动滚动接管吸附 / 匀速 / 跳转 8 秒保持 / 提词台 / 诊断 / 探针）；画布用 `ListView` + `BouncingScrollPhysics` + `CustomPainter` + `TextPainter` 缓存。
- **接口占位**：相机预览 = 纯黑；`SpeechDriver` 接口注入（M3 无驱动 → 点声波钮显示「语音识别将在 M4 接入（原生插件）」，不假装开启）；`RecordingFacade`（倒计时结束 → 「录制将在 M4 接入（相机原生插件）」）；提词台亮度滑杆仅界面状态。
- 契约：12 条 iOS `AppLayerContractTests` 中 8 条行为等价重写（A2 / A4 / A5 / A6 / A9–A12）。
- 调试：`lib/app/debug_scenario.dart`（DEBUG 构建读 SharedPreferences 键 `cuelineShot` 直达指定界面）。

**怎么验证（证据数字）**

- `flutter analyze` 0 问题；`flutter test` **76/76**：单测 47（settings_store 8 / script_repository 6 / script_decoder 7 / line_breaker 7 / prompter_view_model 19）+ 契约 / 组件 29（app_contract 5 / app_shell 7 / prompter_page 17）。
- 跑图对照：iPhone 18 Pro 模拟器 **10 场景**（拍摄 / 美颜 / 排版 / 更多六格 / 外观 / 速度 / 全屏提词台 / 文稿 / 编辑 / 设置）+ Android AVD `CueLine_API36` **2 场景**（选稿引导 → 拍摄页），结构 / 配色 / 间距 / 文字对照 V0.0.049 一致；截图 `docs/M3-Flutter界面复刻截图/`（01–12）。
- 未动：app 版本（仍 V0.0.049）、iOS 原生工程、CueCore、cue_engine。

**工程思维要点 + 真实踩坑**

- **先留接口占位，再填实现**：M3 就把 `SpeechDriver` / `RecordingFacade` 定义好，但占位实现明确告诉用户「M4 接入」，**不假装开启**。
- **对照参照版逐场景跑图**：不是「我觉得像」，是 10 + 2 个场景跟 V0.0.049 截图对照；对照后修了 1 处（文稿页头部改大标题导航栏样式）。
- **测试能抓真 bug**：这一轮测试抓出并修掉 2 个真 bug。
- 踩坑 1：**编辑页顶栏 Stack 被 Column 居中收缩**，导致「取消」被「保存」盖住点不到 → `crossAxisAlignment: stretch`。
- 踩坑 2：**录制键 54 + 2 + 文字高 70 超 1px 溢出** → 文字行高 1.1。
- 踩坑 3：**`withOpacity` 弃用** → 全量改 `withValues`；**`fast_gbk` 只覆盖 GBK 双字节**（GB18030 四字节生僻字返回 null，常用字不受影响）→ 记为已知差异。
- 踩坑 4：**iOS 模拟器 `simctl launch` 的参数域进不了 SharedPreferences** → 改 App 容器 `Preferences` 里的 `flutter.cuelineShot`，`killall cfprefsd` 后重启 App（仅 DEBUG 截图用）。

---

### 4.9 M4 原生插件（2026-12-27 晚 · 代码完成 · 待真机验收）

**目标**

把「必须原生」的能力做成 Flutter 插件 `packages/cueline_native`：相机预览、录制（暂停 / 继续）、拍照、美颜、语音识别、提词台亮度；iOS 复用参照版 Swift，Android 用 Kotlin 新写；Dart 侧接线。

**做了什么（产出物）**

- **新增 `packages/cueline_native/`**：Flutter 插件（`pubspec.yaml` 注册 ios `CueLineNativePlugin` + android `com.cueline.cueline_native`；`lib/cueline_native.dart` 通道客户端 + `CueLineCameraPreview` 预览视图（UiKitView / AndroidView））。
- **iOS**（Swift / SPM）：
  - `ios/cueline_native/Package.swift`（`.iOS('17.0')`）+ `cueline_native.podspec`；
  - 复制参照版 7 个 Swift（`BeautyTuning` 整份 / `BeautyMetalKernel` / `BeautyFilter` / `BeautyCaptureEngine` / `CameraManager` / `SpeechBackend`，去掉 CueCore 依赖）+ 新增 `CueLineNativePlugin.swift`：通道 `cueline/camera`、`cueline/camera_events`、`cueline/speech`、`cueline/speech_events`、`cueline/display` + 平台视图 `cueline/camera_preview`（AVSampleBufferDisplayLayer，scaleX −1 只翻显示层）；
  - Runner 部署目标 15.0→17.0；Info.plist 补 4 条权限文案（相机 / 麦克风 / 相册写入 / 语音识别）。
- **Android**（Kotlin）：
  - `android/build.gradle`（AGP 9 库 + CameraX 1.4.1 core / camera2 / lifecycle / video / view / effects）+ Manifest（CAMERA / RECORD_AUDIO + RecognitionService queries）；
  - `CueLineNativePlugin.kt`：同协议通道 + ActivityAware + **权限请求串行队列** + 平台视图 `CameraPreviewViewFactory`（PreviewView COMPATIBLE）；
  - `CameraController.kt`：ProcessCameraProvider；Preview + VideoCapture（Recorder 按 `getSupportedQualities(SDR)` 选画质，暂停 / 继续，MediaStore 视频带声音）+ ImageCapture（MediaStore JPEG）+ 自写 `BeautyEffect`（CameraEffect，PREVIEW / VIDEO_CAPTURE / IMAGE_CAPTURE，ONE_FOR_ALL_TARGETS）；绑定失败退回无效果；停用时录制先收尾再解绑；
  - `BeautyEffectProcessor.kt`：HandlerThread + EGL14（EGL_RECORDABLE_ANDROID）+ GLES20、SurfaceTexture OES、片元着色器：磨皮 = mix(原图, 3×3 均值, 0.75 × smooth)、清晰 = +(原 − 模糊) × 1.6 × clear、美白 = ×(1 + 0.30 × bright)；
  - `SpeechController.kt`：系统 SpeechRecognizer 循环：onReadyForSpeech→ready、onPartialResults→cumulative、onRmsChanged→level、onResults / NO_MATCH / SPEECH_TIMEOUT→final、其他→error；EXTRA_PREFER_OFFLINE；API 33 EXTRA_BIASING_STRINGS；
  - app AndroidManifest 加 CAMERA / RECORD_AUDIO。
- **Dart 接线**：
  - `native_bridge.dart`：启动 `NativeBridge.probe()`，无插件回退 M3 占位；
  - `native_recording_facade.dart`：状态机 / 暂停计时补偿 / photoSaved 文案；
  - `native_speech_driver.dart`：start 带 locale zh-CN + contextualStrings，denied→'permission-denied'，事件映射；
  - `prompter_page.dart`：原生门面 / 语音工厂 / 预览视图 + 压暗 0.22 + 相机生命周期（进入激活、离开 / 进提词台 / 进编辑页停、返回恢复）+ 设置变化同步美颜；
  - `stage_mode_page.dart`：提词台亮度（读原亮度 → 设当前 → 退出恢复；iOS = UIScreen.main.brightness；Android = 窗口级覆盖，不改系统设置）；
  - VM：`SpeechDriverFactory({contextualStrings})`、start 受理后等 onReady、**连续启动失败 4 次上限按「本会话是否产出文字」判定**、permission-denied 停手、`_biasVocabulary`、`_voiceGeneration` 丢弃迟到回调。

**怎么验证（证据数字）**

- `flutter analyze` 0；`flutter test` **86/86**：M3 的 76 条 + 新增 10 条（`test/native_bridge_test.dart` 5 条：probe / 门面状态机与暂停计时补偿 / 驱动事件映射 / denied + failed / 亮度通道；`app_contract_test` 的 A1 / A3 / A7 / A8 改为对插件 Swift 源码断言 1 条；VM 新增 4 条：失败上限 / 权限被拒 / 词表 / 就绪后立刻出错）。
- **iOS 模拟器**（iPhone 18 Pro，`flutter build ios --simulator --debug` 成功）：probe=ios；权限弹窗文案；语音 ready → toast「语音跟踪已开启」；TCC 拒绝 →「麦克风或语音识别权限被拒绝」；无相机 → statusText「相机不可用」。
- **Android AVD `CueLine_API36`**：probe=android；权限弹窗；预览经 GLES 美颜管线显示；录制（3 秒倒计时 → 录制中 → 暂停计时冻结 00:13 → 继续 → 拍照 → 停止）→ 相册视频 `Movies/CueLine/CueLine_*.mp4` **720×1280 H.264 + AMR-NB 18.087s 645KB**（抽帧正常）；照片 `Pictures/CueLine/CueLine_*.jpg` **1440×1920 39KB**；美颜开关 / 磨皮 100 预览差异（YAVG 4.02）；更多 → 全屏提词台（相机解绑、亮度通道无异常）→ 退出预览恢复；切文稿页 / 回拍摄页相机停 / 恢复。
- **Android 语音**：AVD 系统识别器缺 zh-CN 离线包（SodaSpeechRecognizer error 12）→ 4 次后停手，显示「语音识别无法启动：请检查麦克风权限与系统语音识别是否可用」。
- 截图 11 张：`docs/M4-原生插件截图/`（ios-01 / ios-02、android-01…09 + 拍照成品）。
- **真机待验（未打勾）**：iOS 真机相机预览 / 录制暂停继续 / 拍照 / 美颜 / 跟读（复用 V0.0.049 已验证 Swift 代码，接线后需真机确认）；Android 真机（厂商相机差异、语音识别服务可用性 / 是否改 sherpa-onnx、GLES 美颜性能）。

**工程思维要点 + 真实踩坑**

- **复用已验证的代码**：iOS 插件 = 参照版 Swift 复制、去 CueCore 依赖——V0.0.049 已在真机验证过，少写新代码 = 少踩新坑。
- **同一协议两端实现**：通道名 / 事件名两端一致，Dart 只写一套客户端。
- **每处失败都有兜底**：美颜绑定失败退回无效果；无插件回退 M3 占位；语音 4 次上限。
- **证据要到画面层**：截图、相册文件、抽帧、YAVG 数值——不只看日志。
- 踩坑 1：**插件实例弱引用被释放 → 白屏**：iOS 通道回调弱引用 self，插件实例被释放后 `ping` 无回音 → 改强引用 self。顺带补了 1 处 `import UIKit` 编译错。
- 踩坑 2：**Gradle 9.5 限制**：`plugins {}` 块前面不得有任何语句 → 调整 build.gradle；另有 `ImageCaptureException.imageCaptureError` 编译错。
- 踩坑 3：**模拟器前置摄像头只有 HD**：硬写 FHD 绑定失败 → 按 `Recorder.getSupportedQualities(SDR)` 选画质（AVD 录出 720×1280）。
- 踩坑 4：**相机 / 麦克风并发请求权限，第二个被系统立刻取消** → 改成权限请求串行队列。
- 踩坑 5：**Android 识别器先 ready 再报错（错误码 12）→ 无限重连**：原来「就绪即清零失败计数」会让它永远重试 → 改成按「本会话是否产出文字」判定，4 次后停手。
- 踩坑 6：AVD 配置改前置摄像头前先备份 `config.ini.bak-m4`（设 `hw.camera.front=emulated`）；iOS 模拟器用 TCC 预授权（mic / photos-add / camera）。

---

### 4.10 M5 真机验收 & 切换（未开始）

**目标**

把 J1–J17 / Library / CueLine 三套用例迁到跨平台版（`integration_test`）；iOS 新旧版真机对照；Android 真机首测；达到 parity 后 iOS 切到跨平台版。

**计划产出（还没做）**

- 迁到 Flutter `integration_test` 的用例清单（J1–J17、Library 6 条、CueLine 9 条）；
- iOS 真机对照记录（参照版 vs 跨平台版）；
- Android 真机首测记录；
- 切换决定 + 切换前的数据迁移方案（旧 iOS SwiftData vs 新存储：文稿是纯文本，可导出 / 导入兜底）。

**验收门槛（先写死）**

- 真机三套用例全过；Android 可用。粗估 2–3 天。
- 前置条件：一台安卓真机（用户已连 OPPO PEMM20，待手机上开 USB 调试并允许授权）+ iOS 真机（iPhone 15 Pro Max）。
- 设备结论：iPhone 8 最高 iOS 16.7.x，跑不了 iOS 17 App，用户同意不换机。

**工程思维要点**

- **门槛写死，状态如实**：「待真机验收」不能提前写成「已完成」。
- **已知风险提前想好兜底**：双版本并行期数据不互通 → 文稿 txt 可导出 / 导入兜底。
- **第一次就做对**：M5 之后的新功能（美颜 V2、自动剪辑、商业化）全部做在跨平台版上，不写两遍。

---

### 4.11 上线迭代（M5 之后）

| 方向 | 内容（来自待办 v9） | 状态 |
|---|---|---|
| 美颜 V2 | 按 OpenFilm 调研重做：人脸关键点皮肤掩膜 + 双边磨皮 + 高低频分离回填毛孔 + 清晰重做 + 去瑕疵 / 提亮 / 调色；iOS 用 Vision 关键点 / CoreML + Metal，Android 用 MediaPipe Tasks + OpenGL ES。起因：用户反馈 V1 美颜「形同虚设」 | 待拍板，做在跨平台版 |
| 自动剪辑 | 口播录制后自动剪辑（对标「开拍」）：先记待办，等通知做资料搜集 + 真机操控采集 | 待用户通知 |
| 商业化 | 订阅制实现与呈现 + 边缘情况（订阅生命周期、恢复购买、隐私合规、无账号纯本地、数据迁移等） | 待梳理 |
| AI 1.0 | `ScriptAssistant`：本地违规词词典 + 标点断句建议卡片；StoreKit / 云 AI 评估 | 骨架已落（V0.0.045），未做 |
| Phase 5 验收基建 | 性能探针、真人朗读验收清单、冒烟测试、暴力测试（30 分钟+ 录制、反复切页、低电量 / 高温、100+ 文稿等） | 待做 |

---

## 5. 工程思维篇（15 条可迁移的原则）

| # | 原则（一句人话） | CueLine 真实例子 |
|---|---|---|
| 1 | **先评估，再动手**：先花时间比方案，再决定做不做、怎么做；评估阶段不改产品代码 | M0 用 `docs/平台路线评估.md` 比 4 条路线 × 9 个维度，拍板 Flutter；本轮「只做文档与评估，未安装任何工具链、未改产品代码」 |
| 2 | **保留参照版做对照**：先做一个能跑的标准答案，之后所有改动都跟它比 | V0.0.049 冻结新功能、只修 bug，作参照版：界面截图对照、行为对照、对拍向量来源；M5 达到 parity 前不删 |
| 3 | **先留接口占位，再填实现**：接口先定好，占位实现如实说「还没接」，不假装能用 | M3 就定义 `SpeechDriver` / `RecordingFacade`；点声波钮提示「语音识别将在 M4 接入（原生插件）」；M4 再换上 `NativeSpeechDriver` / `NativeRecordingFacade` |
| 4 | **每步可验证，拿数字说话**：不说「差不多了」，说「多少条全过」 | 81/81、76/76、86/86、18/18、9/9、6/6、`flutter analyze` 0、3.29ms/帧、18.087s、1440×1920 |
| 5 | **用「标准答案」对拍**：拿旧实现的真实输出当金标准，逐项比 | `cuecore_golden.json`（233KB）由 CueCore Swift 真实实现生成，Dart `golden_test.dart` 13 条逐项比对；差 0.00104 也要查清原因再定容差 |
| 6 | **契约测试守底线**：把「代码之间的约定」写成测试，改代码不能毁约 | A1 / A3 / A7 / A8 从「iOS App 源码文本断言」迁成「插件 Swift 源码断言」；8 条行为等价重写（A2 / A4 / A5 / A6 / A9–A12） |
| 7 | **模拟器先行，真机兜底，未验项如实标**：模拟器只证明「大概能跑」 | 踩坑 #12「模拟器 ≠ 真机」；M4 标「代码完成 · 待真机验收」；真机未验项逐条写出来（iOS 真机相机链路 + Android 真机语音 / 美颜性能） |
| 8 | **永远准备 Plan B（降级回退）**：高级方案挂了，自动退回能用的 | Metal 内核失败 → 退回 Core Image 链；Android 美颜绑定失败 → 退回无效果；`NativeBridge.probe()` 探测不到插件 → 退回 M3 占位 |
| 9 | **失败要设上限，防死循环**：自动重试有次数上限，出错要停手给提示 | 语音连续启动失败 4 次上限，显示失败提示；按「本会话是否产出文字」计次；permission-denied 直接停手不重连 |
| 10 | **并发权限要排队**：系统弹窗一次只能处理一个 | Android 相机 / 麦克风并发 `requestPermissions`，第二个被系统立刻取消 → 改成权限请求串行队列 |
| 11 | **改配置前先备份，动手前说清目标 / 风险 / 耗时** | `~/.zshrc` → `.zshrc.bak-cueline-20261227-1315`；AVD → `config.ini.bak-m4`；改配置文件前先备份并验证 |
| 12 | **实时落盘：未落盘 = 没做**：边做边记，别等收工才补 | `docs/devlog.md`：接手先记一行，每完成一步立刻记「改动文件 + 验证证据 + 结论」；卡住要留下可接手状态 |
| 13 | **里程碑不混版本号**：重构里程碑不动 App 版本，只有交付才升版本 | M2 / M3 / M4 记录里都写「未动：app 版本（仍 V0.0.049）」；版本号 0.0.0xx 递增、每次交付 +0.001，不许跳大版本 |
| 14 | **同一份规格两端实现（协议对齐）**：定义一次，两端照做 | 通道名 / 事件名两端一致（`cueline/camera`、`cueline/speech`、`cueline/display`）；`BeautyTuning` 参数规范 iOS / Android 共享 |
| 15 | **验证必须到画面层，不能只看日志数字**：日志全绿也可能画面是错的 | V0.0.040 的教训：探针全绿但 CoreText 文字上下颠倒 → 之后要求截图 / 相册文件 / 抽帧 / YAVG 肉眼确认；「改画布必须真机截图肉眼看」 |

---

## 6. 实操带练手册

> 目标：让一个第一次上手的人，在一台已经装好环境的 Mac 上，把 CueLine 的测试和跨平台版跑起来。
> 环境实录：macOS（Apple Silicon）、Flutter 3.50.1（`/opt/homebrew/share/flutter`）、`ANDROID_HOME=/opt/homebrew/share/android-commandlinetools`、`JAVA_HOME=/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home`、CocoaPods 1.17、Xcode 27.3、AVD `CueLine_API36`。

### 6.1 两档带练方式

| 档位 | 适合谁 | 要做什么 | 不要做什么 |
|---|---|---|---|
| **A 档 · 只做讲演** | 只来听 / 只看、不想装环境 | 打开 `docs/M3-Flutter界面复刻截图/`（12 张）和 `docs/M4-原生插件截图/`（11 张）直接讲；用第 8 章速查卡 + 第 7 章 FAQ 串场；有人问「怎么证明」就指第 4 章的数字 | 不需要装任何工具；不装 Android SDK、不开模拟器 |
| **B 档 · 带练** | 要亲自动手跑起来 | 按 6.2 → 6.3 一步步来：先跑测试（最快、最稳），再开 iOS 模拟器，再开 Android 模拟器，最后真机 | 不要在没备份的情况下改 `~/.zshrc`；不要没授权就装真机包 |

**B 档带练 90 分钟流程单（参考）**：0–10 分钟讲项目（第 2 章）→ 10–25 分钟跑引擎测试（6.3 第 2 步）→ 25–40 分钟跑 Flutter 测试（第 3 步）→ 40–60 分钟 iOS 模拟器（第 4 步）→ 60–80 分钟 Android 模拟器（第 5 步）→ 80–90 分钟看截图、讲踩坑、答疑。

### 6.2 环境清单与前置检查

| 项 | 期望值 | 怎么查 |
|---|---|---|
| 系统 | macOS Apple Silicon | 左上角苹果菜单 → 关于本机 |
| Flutter | 3.50.1（`/opt/homebrew/share/flutter`） | `flutter --version` |
| Dart | 随 Flutter 自带（`/opt/homebrew/bin/dart`） | `dart --version` |
| Android SDK | `ANDROID_HOME=/opt/homebrew/share/android-commandlinetools`（platform 36、build-tools 36.0.0、platform-tools 37.0.3、emulator 37.3.10） | `echo $ANDROID_HOME`、`flutter doctor` |
| Java | OpenJDK 17：`JAVA_HOME=/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home` | `echo $JAVA_HOME` |
| iOS 依赖管理 | CocoaPods 1.17 | `pod --version` |
| Xcode | 27.3 | `xcodebuild -version` |
| iOS 模拟器 | iPhone 18 Pro | `xcrun simctl list devices booted` |
| Android 虚拟手机 | AVD `CueLine_API36`（pixel_8 / Android 16） | `flutter emulators` |
| 安卓真机 | 已开「USB 调试」并允许授权 | `adb devices`（看到序列号 + `device`） |

**一次性环境变量（新终端里先确认；缺了就补）**

```bash
export JAVA_HOME=/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home
export ANDROID_HOME=/opt/homebrew/share/android-commandlinetools
export PATH="$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$PATH"
```

- 要把这三行写进 `~/.zshrc` 让它永久生效：**先备份**（`cp ~/.zshrc ~/.zshrc.bak-$(date +%Y%m%d-%H%M)`），再追加。
- 如果环境是全新的（还没装）：M1 当时的路线是 Homebrew：`brew install --cask flutter`、`brew install cocoapods`、`brew install --cask android-commandlinetools`、`brew install --cask android-studio`、`brew install openjdk@17`；再用 `sdkmanager` 装 platform-tools / emulator / platforms;android-36 / build-tools;36.0.0 / system-images;android-36;google_apis;arm64-v8a，用 `avdmanager` 建 `CueLine_API36`（pixel_8）。下载以 GB 计（Flutter 2.15GB、系统镜像 4.3GB），留足磁盘和时间。

### 6.3 带练步骤（每步：做什么 → 命令 → 预期结果）

#### 第 0 步：进入仓库

```bash
cd /Users/macbookdemimashimima/Projects/CueLine
ls
```

预期：看到 `README.md`、`工作手册.md`、`apps/`、`packages/`、`CueLine/`、`docs/` 等。

#### 第 1 步：确认环境（只读）

```bash
flutter --version
flutter doctor
echo $ANDROID_HOME
echo $JAVA_HOME
flutter devices
flutter emulators
```

预期：Flutter 3.50.1；`flutter doctor` 基本全 ✓；两个环境变量有值；`flutter emulators` 列表里有 `CueLine_API36`。

#### 第 2 步：跑 Dart 引擎测试（最快、最稳，先跑这个）

```bash
cd /Users/macbookdemimashimima/Projects/CueLine/packages/cue_engine
dart pub get
dart analyze
dart test
```

预期：`dart analyze` 0 问题；`dart test` **81/81 全过**（68 条纯逻辑移植 + 13 条 Swift↔Dart 对拍）。
为什么先跑它：纯 Dart，不依赖模拟器、不依赖 Xcode；是「引擎对不对」的最短验证路径。

#### 第 3 步：跑 Flutter 静态检查 + 测试

```bash
cd /Users/macbookdemimashimima/Projects/CueLine/apps/mobile
flutter pub get
flutter analyze
flutter test
```

预期：`flutter analyze` 0 问题；`flutter test` **86/86 全过**（M3 的 76 条 + M4 新增 10 条：`native_bridge_test` 5 条 + 原生契约 1 条 + VM 4 条）。
讲解点：这 86 条里既有「算法 / 存储 / 解码」的单元测试，也有「界面契约 / 组件」测试（按钮有没有接真动作、面板开没开、拖动画布会不会吸附到行锚点）。

#### 第 4 步：iOS 模拟器跑起来

```bash
# 先打开模拟器（任选其一）
open -a Simulator
# 或：xcrun simctl boot "iPhone 18 Pro"

cd /Users/macbookdemimashimima/Projects/CueLine/apps/mobile
flutter devices                                  # 确认能看到 iPhone 18 Pro (booted)
flutter build ios --simulator --debug            # 产物：build/ios/iphonesimulator/Runner.app
xcrun simctl install booted build/ios/iphonesimulator/Runner.app
xcrun simctl launch booted com.cueline.cueline
```

预期：模拟器里出现 CueLine，**默认停在「拍摄」页**；模拟器没有相机 → 状态「相机不可用」；语音权限弹窗（允许）→ toast「语音跟踪已开启」；拒绝 → 权限被拒提示。
讲解点：`flutter build ios --simulator --debug` 是「跨平台版 iOS 模拟器包」；`com.cueline.cueline` 是 Flutter 版的 Bundle ID（参照版是 `com.cueline.p7baf5rl593`，别混）。

#### 第 5 步：Android 模拟器跑起来

```bash
flutter emulators --launch CueLine_API36      # 也可以：emulator -avd CueLine_API36
adb devices                                   # 预期看到 emulator-5554  device
cd /Users/macbookdemimashimima/Projects/CueLine/apps/mobile
flutter build apk --debug                     # 产物：build/app/outputs/flutter-apk/app-debug.apk
adb install -r build/app/outputs/flutter-apk/app-debug.apk
adb shell am start -n com.cueline.cueline/.MainActivity
adb exec-out screencap -p > /tmp/cueline-android.png
```

预期：AVD 起来（当时约 43s）；预览 + 美颜；录制（倒计时 3 秒 → 录制中 → 暂停计时冻结 → 继续 → 拍照 → 停止）；相册里看到 `Movies/CueLine/CueLine_*.mp4`（模拟器 720×1280 H.264 + AMR-NB）和 `Pictures/CueLine/CueLine_*.jpg`（1440×1920）。
注意：AVD 缺 zh-CN 离线语言包 → 语音会重试 4 次后停手并显示失败提示，**这是预期现象，不是代码坏了**。
收尾：`adb emu kill` 关掉模拟器。

> 第一次 `flutter build apk --debug` 可能要很久（当时首次 510.3s：要下 Gradle 9.5、NDK 28；M3 时 Gradle 188s 并自动装了 CMake 3.22.1）——别反复 Ctrl+C。

#### 第 6 步：看实拍截图（不用跑代码也能讲）

| 目录 | 内容 |
|---|---|
| `docs/M3-Flutter界面复刻截图/` | 12 张：01 拍摄页 / 02 美颜面板 / 03 排版面板 / 04 更多六格 / 05 外观面板 / 06 速度面板 / 07 全屏提词台 / 08 文稿页 / 09 编辑页 / 10 设置页 / 11 安卓模拟器_拍摄页 / 12 安卓模拟器_选稿引导 |
| `docs/M4-原生插件截图/` | 11 张：安卓 01 预览与状态胶囊 … 09 拍照成品；iOS 01 语音就绪 toast / 02 语音权限被拒提示 |
| `docs/qcam-参考截图/` | 对标 QCam 的真机参考截图 |

#### 第 7 步：安卓真机装包（带练重点）

1. 手机：设置 → 关于手机 → 连点「版本号」7 次，开「开发者选项」→ 打开「USB 调试」。
2. 用能传数据的 USB 线连 Mac；手机弹出「允许 USB 调试吗？」→ 勾「始终允许」→ 确定。
3. 电脑上确认：

   ```bash
   adb devices          # 预期：序列号 + device（不是 unauthorized）
   ```

4. （建议）把手机设成常亮不关机：开发者选项里的「不锁定屏幕」/「充电时屏幕长亮」，或系统显示设置里把休眠调到最长。
5. 装包并启动：

   ```bash
   cd /Users/macbookdemimashimima/Projects/CueLine/apps/mobile
   flutter build apk --debug
   adb install -r build/app/outputs/flutter-apk/app-debug.apk
   adb shell am start -n com.cueline.cueline/.MainActivity
   ```

6. 手机上首次进入会弹权限：相机、麦克风（以及系统语音识别，若机型有）→ 依次允许。
7. 验收动作：拍一张 / 录一段（暂停一下再继续）/ 开美颜看预览变化 / 进全屏提词台再退出看预览恢复 / 切到文稿页再回来。

> 当前进度提示（2026-12-27 晚）：用户已连安卓真机（OPPO PEMM20），但 `adb devices` 还没有设备——需要在手机上开 USB 调试并点「允许调试授权」。授权后这一步就是 M4 真机验收的开场。
> 说明：M4 的真机验收结果还没出来；上面第 5–7 步是操作路径，不是「已通过」的结论。

#### 第 8 步：iOS 真机（高阶；参照版路径，跨平台版待 M5）

- 参照版（iOS 原生）：`xcodegen generate` → `xcodebuild build -project CueLine.xcodeproj -scheme CueLine -destination 'platform=iOS,id=<UDID>' -allowProvisioningUpdates` → `xcrun devicectl device install app --device <UDID> <CueLine.app 路径>`；签名是个人团队 `7BAF5RL593`，免费签名 7 天到期要重装。
- 跨平台版 iOS 真机：属于 M4 待验 / M5 的内容，还没做；走 Xcode 给 `apps/mobile/ios` 选签名团队、信任开发者后再装（到时按 M5 的验收清单来）。
- 查 UDID：`xcrun devicectl list devices`。

#### 第 9 步：收尾与核对

```bash
adb emu kill                      # 关 Android 模拟器
git status                        # 看有没有意外改动（带练不该改仓库）
```

- 带练结束前，把「做了什么、跑了什么、结果数字」记一句话（正式项目里写 `docs/devlog.md`；教学练习时写在纸上或自己的笔记里）。

### 6.4 常见报错怎么办

| 现象 | 原因 | 怎么办 |
|---|---|---|
| `zsh: command not found: flutter` / `dart` | PATH 里没有 Flutter | 确认 `/opt/homebrew/bin/flutter` 存在；`source ~/.zshrc` 或重开终端 |
| `flutter` / `adb` 找不到 | 环境变量没写进 `~/.zshrc` | 补 6.2 的三行 `export`（先备份 `~/.zshrc`） |
| `flutter build apk` 报找不到 Java / `JAVA_HOME` | 没设 `JAVA_HOME` | `export JAVA_HOME=/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home` |
| `sdkmanager` / `adb` 找不到 | `ANDROID_HOME` 没设 / platform-tools 不在 PATH | `export ANDROID_HOME=/opt/homebrew/share/android-commandlinetools`，把 platform-tools、emulator 加进 PATH |
| 首次 `flutter build apk --debug` 很久 | 首次要下 Gradle 9.5、NDK 28（当时 510.3s） | 正常，耐心等；别反复 Ctrl+C |
| `adb devices` 显示 `unauthorized` | 手机上没点「允许 USB 调试」 | 看手机弹窗点允许；`adb kill-server && adb start-server` 再试 |
| `adb devices` 空的 | 没开 USB 调试 / 线只能充电 / 没选对 USB 模式 | 开发者选项里开 USB 调试；换能传数据的线；插拔换口；确认 USB 模式是「传输文件」 |
| Gradle 报 `plugins {}` 之前不能有语句 | Gradle 9.5 更严 | 把 `plugins {}` 放在 build.gradle(.kts) 最前面，别的语句放后面（仓库已按此配置） |
| 模拟器前置摄像头只有 720p | AVD 模拟前置摄像头只支持 HD | 正常；代码按 `Recorder.getSupportedQualities(SDR)` 选画质，不硬写 FHD |
| 安卓语音显示「语音识别无法启动…」（错误码 12） | AVD 缺 zh-CN 离线语言包（SodaSpeechRecognizer error 12） | 正常：会重试 4 次后停手显示提示；真机再验，不行再换 sherpa-onnx |
| `flutter build ios --simulator` 报部署目标不对 | Runner 需 iOS 17.0（由 15.0 改上来） | 确认 Runner 的 `IPHONEOS_DEPLOYMENT_TARGET=17.0` 与 SPM 插件 `.iOS('17.0')` 一致 |
| 模拟器截图直达 `cuelineShot` 没反应 | `simctl launch` 的参数域进不了 SharedPreferences | 改 App 容器 `Preferences` 里的 `flutter.cuelineShot`，`killall cfprefsd` 后重启 App（仅 DEBUG） |
| 模拟器里相机显示「相机不可用」 | iOS 模拟器没有摄像头 | 正常；要拍要录必须用真机 |
| iPhone 装完 7 天后打不开 | 免费签名 7 天到期 | 重新用 Xcode 装一次 |
| `xcodebuild test` 收尾卡在 Password | 已知卡顿 | 用两步走：`build-for-testing` + `test-without-building`（参照版） |
| `cd apps/mobile && flutter test` 条数不是 86 | 仓库版本不是 2026-12-27 晚这版 | 核对 `git log --oneline -3` 是不是 M4 提交 `a7e2162` 这条线 |

---

## 7. 直播 / 教学 FAQ（12 问）

**Q1：为什么不用 React Native 或 KMP（Kotlin Multiplatform）？**
A：这是 M0 用 4 条路线 × 9 个维度比较后的结论（`docs/平台路线评估.md`）。Flutter 在「一套代码覆盖 iOS + Android」「自绘 / 动画 / 60fps 能力」「开发速度 / AI 协作」占优。React Native 依赖原生视图，在「实时相机 + 滤镜 + 60fps 自绘」上不占优；KMP 偏工程团队、iOS 端不可控点较多；双原生体验最好但工作量翻倍、最慢。CueLine 把「界面 + 业务」交给 Flutter，把「硬功能」（相机 / 美颜 / 语音）留给原生插件——iOS 现有的原生相机 / 美颜代码不浪费，Android 原生的坑本来就躲不开。

**Q2：为什么自己写提词界面 / 滚动，不用现成组件？**
A：提词画布要求 60fps 丝滑：只画可见行、局部重绘、米金锚点条、上下渐隐、弹簧追连续目标——现成滚动组件不够用。早期架构债是：30fps Timer + SwiftUI 每帧重算 + 目标按行跳 + 拖动手势无惯性 → 后来换成 UIScrollView + CoreText + CADisplayLink + 临界阻尼弹簧 + 连续目标；Flutter 版用 `ListView` + `BouncingScrollPhysics` + `CustomPainter` + `TextPainter` 缓存 + Ticker 移植同一套口径。

**Q3：为什么 Android 语音先用系统识别器？**
A：这是 PoC 选型：Android 没有 SFSpeech 等价物。候选有系统 `SpeechRecognizer`、`sherpa-onnx`（端侧流式中文）、Vosk。M4 先把系统 `SpeechRecognizer` 接上（离线优先 `EXTRA_PREFER_OFFLINE` + API 33 词表 `EXTRA_BIASING_STRINGS`；一句结束 / NO_MATCH / SPEECH_TIMEOUT 按 final 快速重连）。AVD 实测：缺 zh-CN 离线语言包 → `SodaSpeechRecognizer` **错误码 12**。真机验可用性，不行再换 `sherpa-onnx`。

**Q4：什么叫对拍（golden）？**
A：用「参照版的真实实现」当标准答案：用 CueCore 的 Swift 真实现跑出 `test/golden/cuecore_golden.json`（233KB），Dart 侧 `golden_test.dart` 13 条逐项比对。首跑抓到 1 个差异：LUT 总和差 0.00104 超 0.001 容差 → 查明是 Swift Float32 vs Dart Float64 的累加误差（单点约 1e-7）→ 总和容差放宽到 0.05（单点仍 1e-6），不是算法错。

**Q5：86/86、81/81、76/76 是什么？**
A：
- `cue_engine`（`dart test`）**81/81**：68 条纯逻辑移植 + 13 条对拍。
- `apps/mobile`（`flutter test`）**86/86**：M3 的 76 条（单测 47 + 契约 / 组件 29）+ M4 新增 10 条（`native_bridge_test` 5 + 原生契约 1 + VM 4）。
- **76/76** 是 M3 时点的数字（后来 M4 加到 86）。
- 参照版 CueCore（`swift test --enable-xctest`）81 条 = 68 纯逻辑 + 12 契约 + 1 Dump（数字和 Dart 的 81 刚好一样，但组成不同）。
- 参照版真机 UI 测试：DeviceReviewUITests **18/18**、CueLineUITests **9/9**、LibraryUITests **6/6**（V0.0.049）。

**Q6：为什么 M4 没在真机上测完不算完成？**
A：M4 的验收门槛写的是「iOS 真机：预览 / 录制暂停继续 / 拍照 / 美颜 / 跟读与旧版一致；Android 真机：同样跑通」。模拟器 ≠ 真机（工作手册踩坑 #12）：模拟器没有真摄像头、真麦克风；安卓真机还有厂商相机差异、系统语音服务可用性、GLES 美颜性能等变量。所以 M4 的状态写成「代码完成、模拟器实测通过、**待真机验收**」，不打勾。

**Q7：App 版本号为什么不升？**
A：版本号只在交付时升：0.0.0xx 递增、每次交付 +0.001、不许跳大版本，三处同步（`CHANGELOG.md`、`UpdateLog.swift`、`project.yml`）。M2 / M3 / M4 是同一版本下的「重构里程碑」，不对外交付新 App；每次记录都写「未动：app 版本（仍 V0.0.049）」。参照版是 V0.0.049，跨平台版 pubspec 也写 `0.0.049+49`。

**Q8：验收标准是什么？**
A：两层。**产品层**：8 条验收口径（导入即跟读 / 连续朗读无滞后 / 插话原地等待 / 停顿停住 / 跳段重锚定 / 读错同音字不错位 / 同义句不抖 / 滚动丝滑）+ 补充体验条款（当前行固定在 56% 锚点、跟手 + 惯性、上下渐隐）。**里程碑层**：每个 M 都有门槛（M2「Dart 测试全过 + 对拍一致」；M3「与 V0.0.049 截图对照一致」；M4「真机一致」；M5「真机三套用例全过，Android 可用」）。另外还有交付门槛铁律：改引擎必跑测试、验证必须到画面层、改前备份、工作记录实时落盘、提交只在本地（推送先问）、版本号规则。

**Q9：为什么要保留「参照版」V0.0.049？**
A：冻结新功能、只修 bug；三个用途：界面截图对照、行为对照、对拍向量来源；M5 达到 parity 之前不删。

**Q10：什么是契约测试？**
A：不测某个算法，测「代码之间的约定」。参照版的 12 条 `AppLayerContractTests` 里：8 条在 Flutter 里行为等价重写（A2 就绪 / 极简对齐、A4 画布接 VM、A5 工具键真动作、A6 阅读行口径、A9 / A10 跟读常驻 + 重连保游标、A11 8 秒保持期、A12 token 域稿件键）；4 条属 iOS 原生语音后端源码契约（A1 音量节流、A3 下载进度、A7 麦克风 tap 日志、A8 音频会话模式），M4 改为对插件 Swift 源码断言。

**Q11：为什么跨平台还要写原生插件？**
A：因为相机、GPU 美颜、语音识别这些「系统能力」各平台不通用。官方 camera 插件不够用（要自定义滤镜、暂停 PTS、最新滤镜帧拍照）→ 自己写插件：iOS 复用现有 Swift（CameraManager + BeautyCaptureEngine + BeautyMetalKernel + SFSpeech），Android 新写 CameraX + GLES 着色器 + 系统 SpeechRecognizer。Flutter 只管界面和业务。

**Q12：现在能直接在安卓手机上用吗？**
A：截至 2026-12-27 晚：M4 代码完成、模拟器实测通过、**待真机验收**（iOS 真机 + 安卓真机）；M5 未开始；唯一已交付可用的是 iOS 参照版 V0.0.049。用户已连安卓真机（OPPO PEMM20），要等手机上开 USB 调试并允许授权后，才能装 `app-debug.apk` 做真机验收；验收通过并走到 M5 的 parity 之后，iOS 才切跨平台版。鸿蒙本轮不做但预留（引擎纯 Dart、接口抽象、参数规范共享）。

---

## 8. 一页速查卡（可截图 / 打印）

### 8.1 术语速查（25 个高频词，一行一个）

| 术语 | 一行解释 |
|---|---|
| Flutter / Dart | 跨平台界面框架 / 它的语言；CueLine 一套界面代码跑 iOS + Android |
| 原生 App | 用系统官方语言写的 App：iOS = Swift，Android = Kotlin |
| 参照版 V0.0.049 | 冻结的 iOS 原生版，当标准答案（截图 / 行为 / 对拍来源） |
| M0–M5 | 评估 → 工具链 + 空壳 → 引擎 → 界面 → 原生插件 → 真机验收 & 切换 |
| parity | 和参照版「对得上、一样能用」 |
| Widget / State / ViewModel | 界面积木 / 此刻的情况 / 页面背后的大脑 |
| Ticker 帧驱动 | 屏幕每 1/60 或 1/120 秒推一帧，驱动滚动 |
| CustomPaint 自绘 | 自己画文字和装饰（提词画布） |
| cue_engine | 纯 Dart 核心引擎（零 Flutter 依赖），81/81 测试 |
| 分词 / 拼音键 | 中文逐字、英文整词、数字逐位；读音键让同音字不错位 |
| FollowMatcher | 跟读匹配：近处精确 → 模糊 LCS → 跳段找回；只进不退 |
| 游标 cursor | 已念完第几个 token；阅读行 = `lineOfToken[cursor]` |
| 窄窗口对齐 | 只在游标附近一小段找匹配，不全文乱搜 |
| 断行 | 按标点「气口」切行，约 7–11 字 / 行 |
| 弹簧物理 | 临界阻尼弹簧追连续目标，滚动不抖 |
| 单元测试 / 对拍 / 契约测试 | 小考卷 / 拿旧实现当标准答案比对 / 守住代码之间的约定 |
| AVFoundation / Metal | 苹果音视频框架 / 苹果 GPU 图形接口（美颜 3.29ms/帧） |
| CameraX | Android 官方相机库（Preview + VideoCapture + ImageCapture） |
| OpenGL ES / EGL / 着色器 | Android 图形接口 / 连接层 / GPU 逐像素小函数（美颜） |
| SurfaceProcessor / CameraEffect | CameraX 的「帧送出去前插一手」接口，一条管线供预览 / 录像 / 拍照 |
| SFSpeechRecognizer / SpeechRecognizer | iOS / Android 的系统语音识别 |
| contextualStrings 词表 | 告诉识别器稿件里的专有名词 |
| MediaStore | Android 相册登记处（Movies/CueLine、Pictures/CueLine） |
| MethodChannel / EventChannel / PlatformView | 一问一答 / 原生主动汇报 / 原生画面嵌进 Flutter |
| 降级回退 / 失败上限 | 挂了自动退回能用的 / 重试最多 4 次就停手 |

### 8.2 流程六步（M0–M5）

| 步 | 名字 | 状态 | 一句话 |
|---|---|---|---|
| M0 | 平台路线评估 | 已完成 2026-12-27 | 四方案对比 → Flutter + Dart 引擎 + 原生插件 |
| M1 | 工具链 + 空壳工程 | 已完成 2026-12-27 下午 | Flutter 3.50.1 / Android SDK 36 / AVD `CueLine_API36`；空壳双模拟器跑通 |
| M2 | 核心引擎移植 + 对拍 | 已完成 2026-12-27 傍晚 | `packages/cue_engine`；`dart test` 81/81（68 + 13） |
| M3 | 界面复刻 | 已完成 2026-12-27 晚 | `apps/mobile` 全套界面接引擎；`flutter test` 76/76；12 场景跑图 |
| M4 | 原生插件 | **代码完成 · 待真机验收** | `packages/cueline_native`；`flutter test` 86/86；模拟器实测通过 |
| M5 | 真机验收 & 切换 | 未开始 | iOS 真机 + Android 真机；parity 后 iOS 切跨平台版 |

### 8.3 核心数字

| 类别 | 数字 |
|---|---|
| 测试 | CueCore 81；`cue_engine` 81/81（68 移植 + 13 对拍）；`apps/mobile` 86/86；analyze 0；真机 DeviceReview 18/18、CueLineUITests 9/9、LibraryUITests 6/6 |
| 引擎 | CueCore 1,202 行 / 8 模块；拼音表 27,584 字 → 1,285 读音组（873 兜底）；繁转简 3,074；golden JSON 233KB；VM 1,068 行 |
| 美颜性能（iOS 真机 1080p） | Metal 两趟融合内核 3.29ms/帧（p95 3.5–7.4ms，零丢帧）；Core Image 回退链 12–13ms；bypass 2.25–2.5ms |
| M4 模拟器实测 | 视频 720×1280 H.264 + AMR-NB 18.087s 645KB；照片 1440×1920 39KB；美颜差异 YAVG 4.02；暂停计时冻结 00:13；失败上限 4 次 |
| 默认参数 | 字号 33；行高 1.15；边距 10%；锚点 56%；浓度 35%；倒计时 3 秒；美颜 30 / 15 / 20；速度档 13（78pt/s）；跳转保持期 8 秒；静音阈值 1.2s |
| 环境 | Flutter 3.50.1；Android SDK 36；OpenJDK 17；CocoaPods 1.17；Xcode 27.3；AVD `CueLine_API36` |
| 截图 | M3 12 张（iOS 10 + Android 2）；M4 11 张 |
| 版本 | V0.0.049（参照版 + 跨平台版 pubspec `0.0.049+49`）；0.0.0xx 递增，交付 +0.001 |

### 8.4 30 秒口播稿（直播开场）

> CueLine 是一个语音跟读提词器：你念到哪，屏幕上的字就跟到哪；插话它等，跳段它找回。我们把它从 iOS 原生版，重构成 Flutter 跨平台——一套界面跑 iOS 和 Android，核心算法用纯 Dart 引擎，81 条测试全过，还跟旧版 Swift 实现做了 13 条对拍；相机、美颜、语音写成两端原生插件，模拟器已经实测通过，下一步就是真机验收。整个流程切成 M0 到 M5 六个里程碑，每一步都拿数字说话。

### 8.5 关键文件路径速查

| 想看什么 | 去哪看 |
|---|---|
| 项目总览 / 当前状态 | `README.md`、`工作手册.md`（v4.12） |
| 为什么选 Flutter（M0） | `docs/平台路线评估.md` |
| 待办 v9（M0–M5 表格） | `docs/待办.md` |
| 实时工作记录（踩坑都在里面） | `docs/devlog.md` |
| 版本更新日志 | `CHANGELOG.md` |
| Dart 引擎说明 | `packages/cue_engine/README.md` |
| 美颜 V1 实现方案 / OpenFilm 调研 | `docs/美颜V1-实现方案.md`、`docs/调研-OpenFilm.md` |
| M3 截图 / M4 截图 | `docs/M3-Flutter界面复刻截图/`、`docs/M4-原生插件截图/` |
| 品牌配色 | `apps/mobile/lib/app/theme.dart` |
| 语音 / 录制接口 | `apps/mobile/lib/prompter/speech_driver.dart`、`recording_facade.dart` |
| 原生插件 | `packages/cueline_native/`（`ios/`、`android/`、`lib/`） |

---

## 资料来源

本文所有数字、日期、结论均来自以下仓库文档与代码（2026-12-27 晚仓库状态）：

- `README.md`
- `工作手册.md`（v4.12；重点：§1 当前状态、§2 验收口径、§4 架构、§6 交付门槛、§7 验证命令、§8 事故与踩坑、§10「M4 落地记录」「M3 落地记录」「M2 落地记录」「M1 落地记录」「V0.0.049 落地记录」）
- `docs/平台路线评估.md`（含「M3 口径备注」「M4 口径备注」）
- `docs/待办.md`（v9；M0–M5 表格）
- `docs/devlog.md`（2026-12-27 M1–M4 进度行与踩坑）
- `CHANGELOG.md`（V0.0.041–V0.0.049）
- `docs/美颜V1-实现方案.md`（「落地结果」）
- `docs/调研-OpenFilm.md`
- `packages/cue_engine/README.md`
- `apps/mobile/lib/app/theme.dart`
- `apps/mobile/lib/prompter/speech_driver.dart`、`apps/mobile/lib/prompter/recording_facade.dart`
- `packages/cueline_native/` 目录结构（`ios/cueline_native/Sources/cueline_native/`、`android/src/main/kotlin/com/cueline/cueline_native/`、`lib/cueline_native.dart`）
- `docs/M3-Flutter界面复刻截图/`、`docs/M4-原生插件截图/`（截图清单）
- `PRD.md`（窄窗口局部序列对齐、验收口径的历史出处）
