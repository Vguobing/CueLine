# CueLine — 语音跟读提词器

把稿子导进 iPhone，开口朗读，文字跟着你走；念稿外的话它停；回到稿子它接上；跳读它自己找回。对标 QCam 的智能跟读，全程本地运行、零上传。

**当前版本 V0.0.049**（美颜 V1 已上线：磨皮 / 美白 / 清晰（默认 30/15/20）+ 总开关，预览 = 录制 = 拍照同一条滤镜链同一帧；Metal 两趟融合内核 3.29ms/帧 @1080p 零丢帧（Core Image 原链保留回退）；录制切 AVAssetWriter 支持暂停/继续；拍照取最新滤镜帧；打开 App 默认直接进「拍摄」页 ｜ 之前：第三轮界面改版 + 美颜面板 UI（V0.0.048）、Phase 1–4、智能自动断行、倒计时、稿件库重做 等）｜ 平台重构进行中：M0 评估 ✅ → M1 工具链 + Flutter 空壳 `apps/mobile` ✅ → M2 Dart 引擎 `packages/cue_engine` ✅（81 条测试全过 + Swift↔Dart 对拍一致）→ **M3 Flutter 界面复刻 ✅**（文稿/编辑/拍摄提词画布 + 五键工具栏 + 排版·美颜·外观·速度面板/全屏提词台/设置；相机与语音为接口占位；`flutter test` 76/76、`flutter analyze` 0 问题；iOS + Android 模拟器跑图对照 V0.0.049 一致；见 `docs/平台路线评估.md`、`docs/M3-Flutter界面复刻截图/`）→ **M4 原生插件 🔶 代码完成 + 安卓真机验收 ✅ 2026-12-28**（`packages/cueline_native`：iOS 复用参照版 Swift 封插件；Android CameraX + GLES 美颜 + 系统 SpeechRecognizer；Dart 接线预览/录制/拍照/语音/提词台亮度；`flutter test` 87/87、`flutter analyze` 0；iOS 模拟器 + Android AVD 实测通过；**OPPO PEMM20 真机验收**：预览/美颜/录制暂停继续/拍照/提词台/切页全过，修「录制计时不刷新」bug 并重装复验；Android 系统无语音识别服务 → 跟读待换 sherpa-onnx；iOS 真机待验；截图 `docs/M4-原生插件截图/`）→ M5 验收切换 → 美颜 V2 / 自动剪辑 / 商业化 → Phase 5 → AI 1.0（`docs/待办.md` v10）→ 完整路线见 `工作手册.md` 第 10 节。

## 文档（先读工作手册）

| 文件 | 内容 |
|---|---|
| [`工作手册.md`](工作手册.md) | **唯一权威**：架构、现状、踩坑、验证命令、路线图 |
| [`docs/qcam-对标笔记.md`](docs/qcam-对标笔记.md) | QCam 真机实测结论 + 差距表（截图在 `docs/qcam-参考截图/`） |
| [`docs/devlog.md`](docs/devlog.md) | 实时工作记录 |
| [`docs/待办.md`](docs/待办.md) | 用户真机反馈整理的待办（文字位置 / 自动断行 / 动态声波 / 工具条改版 / AI 与上架地基 / 美颜） |
| [`docs/美颜-抖音采集报告.md`](docs/美颜-抖音采集报告.md) | 真机采集抖音「美颜」面板：29 项结构 / 默认值 / 滑杆 / 观感（截图在 `docs/美颜采集/抖音-截图/`） |
| [`docs/稿件库重做.md`](docs/稿件库重做.md) | 稿件库交互重做：真机复现的问题、改法、测试（V0.0.047） |
| [`docs/美颜方案.md`](docs/美颜方案.md) | 美颜 V1 决策（V0.0.049 已上线）：只做磨皮/美白/清晰、默认值、界面（入口=工具栏第 2 键 美颜）、技术路线、验收 |
| [`docs/M3-Flutter界面复刻截图/`](docs/M3-Flutter界面复刻截图/) | M3 Flutter 界面复刻实拍：iOS 模拟器 10 场景（拍摄/美颜/排版/更多六格/外观/速度/全屏提词台/文稿/编辑/设置）+ Android 模拟器 2 场景，对照 V0.0.049 真机截图 |
| [`docs/M4-原生插件截图/`](docs/M4-原生插件截图/) | M4 原生插件实拍：iOS 模拟器（语音就绪 toast / 权限被拒提示）+ Android AVD（预览+美颜、录制中、暂停计时冻结、美颜面板/关闭/磨皮100、全屏提词台、退出恢复预览、拍照成品） |
| [`docs/平台路线评估.md`](docs/平台路线评估.md) | 平台路线评估（2026-12-27 拍板）：Flutter 跨平台 + Dart 移植 CueCore + 原生媒体插件；CueCore 可共享/原生重写清单、迁移计划 M0–M5、风险、鸿蒙预留 |
| [`docs/调研-OpenFilm.md`](docs/调研-OpenFilm.md) | OpenFilm 调研（2026-12-27）：美颜怎么实现（关键点掩膜 + 双边磨皮 + 高低频分离）与自动剪辑可借鉴资料（film.html 时间线 / WebVTT 词级时间 / 填充词词表） |
| [`docs/美颜V1-实现方案.md`](docs/美颜V1-实现方案.md) | 美颜 V1 滤镜实现方案预研 + 落地结果（V0.0.049 已落地）：滤镜链公式 / 相机管线改造 / Metal 融合内核真机 3.29ms/帧 / J12–J17 验收 / 四步实现顺序 |
| `docs/稿件/` | 两篇 AI 主题口播稿 txt（英文 505 词 / 中英混合约 550 字），可导入 CueLine 试跟读与断行 |
| [`docs/设计-第三轮界面改版.md`](docs/设计-第三轮界面改版.md) | 第三轮界面改版 v4 定稿（已落地 V0.0.048）：固定底栏=拍摄/文稿/设置；工具栏=复位/美颜/录制/排版/更多（录制居中）；改名挪位；文稿页交互；美颜面板；卡顿诊断与修法 |
| [`docs/设计-第三轮界面改版-视觉版/index.html`](docs/设计-第三轮界面改版-视觉版/index.html) | 第三轮界面改版视觉版：可点的拍摄页/文稿页 HTML 样机（底图为 V0.0.047 真机截图） |
| [`docs/设计-底部工具条与录制键.md`](docs/设计-底部工具条与录制键.md) | 底部主控胶囊 + 录制键改版设计提案（待拍板） |
| [`docs/地基-AI与上架.md`](docs/地基-AI与上架.md) | AI 端口 / 收费权益 / 数据模型 / 上架合规 六个月规划（待沟通） |
| [`PRD.md`](PRD.md) | 原始需求边界 |
| [`CHANGELOG.md`](CHANGELOG.md) | 版本更新日志 |
| `docs/archive/` | 历史交接文档（只读） |

## 项目结构

```
CueCore/            平台无关引擎包（纯 Swift）
  Sources/CueCore/  FollowMatcher（跟读核心）· FollowEngine · ScriptIndex · ScrollPhysics · SmartLineBreak · ScriptAssistant · Entitlements · BeautyTuning
  Tests/            81 项单元测试
packages/cue_engine/ 纯 Dart 核心引擎（M2：CueCore 的 Dart 移植，8 模块 + 拼音/繁转简生成表；81 项 Dart 测试 = 68 条纯逻辑移植 + 13 条 Swift↔Dart 对拍；说明见包内 README.md）
apps/mobile/        Flutter 跨平台 App（M3 界面复刻 + M4 原生接线：lib/{app,models,data,library,prompter,settings}，接 cue_engine 与 cueline_native；无原生插件时回退 M3 占位）
packages/cueline_native/ 原生媒体插件（M4：iOS SPM 复用参照版 Swift；Android CameraX + 自写 GLES 美颜 + 系统 SpeechRecognizer；Dart 通道客户端 + 相机预览平台视图）
CueLine/            iOS 原生 App（SwiftUI，iOS 17+；V0.0.049 参照版，重构期冻结新功能）
  Prompter/         提词浮窗、渲染画布、换行器、编排器、相机/录制
  Beauty/           美颜滤镜（BeautyCaptureEngine / BeautyMetalKernel / BeautyFilter / BeautyPreviewView）
  Voice/            SFSpeechRecognizer 端侧识别
  Library/ Settings/ Models/ Support/ App/
UITests/            XCUITest（CueLineUITests / LibraryUITests / DeviceReviewUITests / DouyinReviewUITests / QCamReviewUITests）
docs/               笔记、devlog、归档、QCam 参考截图
references/         开源参考仓库（本地，不入库）
project.yml         XcodeGen 工程定义（改后 xcodegen generate）
```

## 常用命令

```bash
cd CueCore && swift test --enable-xctest        # 引擎单测（改引擎必跑；参照版，81 项）
cd packages/cue_engine && dart test             # Dart 引擎测试（81 项：68 移植 + 13 Swift↔Dart 对拍）
cd apps/mobile && flutter analyze && flutter test   # Flutter 界面静态检查 + 76 条测试（单测 47 + 契约/组件 29）
cd apps/mobile && flutter build ios --simulator --debug   # 跨平台版 iOS 模拟器包（flutter build apk --debug 出安卓包）
xcodegen generate                               # 新增 Swift 文件后重新生成工程
xcodebuild build -project CueLine.xcodeproj -scheme CueLine \
  -destination 'platform=iOS,id=<UDID>' -allowProvisioningUpdates
```

真机回灌验证、UI 测试两步走等命令详见 `工作手册.md` 第 7 节。

## 开源许可

- [lelanddutcher/open-prompter](https://github.com/lelanddutcher/open-prompter)（MIT）：滚动控制器移植、语音后端架构参考
- [sashamitrovich/Cue](https://github.com/sashamitrovich/Cue)（MIT）：增量 delta 思路参考
- [Yukk1No/promptpad](https://github.com/Yukk1No/promptpad)（MIT）：音近匹配思路参考
- `1065483369-hub/tubuguai-teleprompter`（GPL-3.0）：仅参考算法思路，未并入代码
