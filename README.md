# CueLine — 语音跟读提词器

把稿子导进 iPhone，开口朗读，文字跟着你走；念稿外的话它停；回到稿子它接上；跳读它自己找回。对标 QCam 的智能跟读，全程本地运行、零上传。

**当前版本 V0.0.048**（第三轮界面改版已交付：固定底栏 拍摄·文稿·设置 + 拍摄页五键工具栏 复位·美颜·录制·排版·更多（录制居中）+ 美颜面板 + 文稿页重做（点行=编辑/行尾▶提词/编辑页▶开始提词）+ 卡顿修复（离开拍摄页/全屏/编辑停相机）+ 40pt 绿色写文稿 + 跟读关闭灰白 + 方框默认高度改中 ｜ 之前：Phase 1–4、智能自动断行、倒计时、稿件库重做 等）｜ 下一步：美颜 V1 滤镜 V0.0.049（`docs/美颜V1-实现方案.md`）→ Phase 5 验收基建 → AI 1.0（`docs/待办.md`）→ 完整路线见 `工作手册.md` 第 10 节。

## 文档（先读工作手册）

| 文件 | 内容 |
|---|---|
| [`工作手册.md`](工作手册.md) | **唯一权威**：架构、现状、踩坑、验证命令、路线图 |
| [`docs/qcam-对标笔记.md`](docs/qcam-对标笔记.md) | QCam 真机实测结论 + 差距表（截图在 `docs/qcam-参考截图/`） |
| [`docs/devlog.md`](docs/devlog.md) | 实时工作记录 |
| [`docs/待办.md`](docs/待办.md) | 用户真机反馈整理的待办（文字位置 / 自动断行 / 动态声波 / 工具条改版 / AI 与上架地基 / 美颜） |
| [`docs/美颜-抖音采集报告.md`](docs/美颜-抖音采集报告.md) | 真机采集抖音「美颜」面板：29 项结构 / 默认值 / 滑杆 / 观感（截图在 `docs/美颜采集/抖音-截图/`） |
| [`docs/稿件库重做.md`](docs/稿件库重做.md) | 稿件库交互重做：真机复现的问题、改法、测试（V0.0.047） |
| [`docs/美颜方案.md`](docs/美颜方案.md) | 美颜 V1 决策：只做磨皮/美白/清晰、默认值、界面（入口=工具栏第 2 键 美颜）、技术路线、验收 |
| [`docs/美颜V1-实现方案.md`](docs/美颜V1-实现方案.md) | 美颜 V1 滤镜实现方案预研（V0.0.049）：滤镜链公式 / 相机管线改造 / Mac 性能基准 / J10–J15 验收 / 四步实现顺序 |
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
  Sources/CueCore/  FollowMatcher（跟读核心）· FollowEngine · ScriptIndex · ScrollPhysics · SmartLineBreak · ScriptAssistant · Entitlements
  Tests/            67 项单元测试
CueLine/            iOS App（SwiftUI，iOS 17+）
  Prompter/         提词浮窗、渲染画布、换行器、编排器、相机/录制
  Voice/            SFSpeechRecognizer 端侧识别
  Library/ Settings/ Models/ Support/ App/
UITests/            XCUITest（CueLineUITests / LibraryUITests / DeviceReviewUITests / DouyinReviewUITests / QCamReviewUITests）
docs/               笔记、devlog、归档、QCam 参考截图
references/         开源参考仓库（本地，不入库）
project.yml         XcodeGen 工程定义（改后 xcodegen generate）
```

## 常用命令

```bash
cd CueCore && swift test --enable-xctest        # 引擎单测（改引擎必跑）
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
