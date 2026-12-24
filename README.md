# CueLine — 语音跟读提词器

把稿子导进 iPhone，开口朗读，文字跟着你走；念稿子外的话它停下等你；回到稿子它立刻接上；跳读它自己找回位置。全程本地运行，零上传。

## 一、明早真机安装（5~10 分钟一次性设置）

### 第 1 步：连接 iPhone
- 用数据线把 iPhone 连到这台 Mac
- iPhone 弹出「信任此电脑」→ 点**信任**，输手机密码

### 第 2 步：登录 Apple ID（免费签名用）
- 打开 `CueLine.xcodeproj`（Xcode 会自动打开工程）
- Xcode 菜单栏 → **Xcode → Settings… → Accounts** → 左下角 **+** → **Apple ID** → 登录你的 Apple ID
- 登录后进入 **Signing & Capabilities** 标签页（选中左侧 CueLine target）：勾选 **Automatically manage signing**，**Team** 下拉里选你的（个人）团队

### 第 3 步：安装运行
- Xcode 顶部设备栏选中你的 iPhone
- 按 **▶ Run**（或 Cmd+R）
- 第一次会提示签名/注册设备 → 同意即可

### 第 4 步：iPhone 上信任开发者
- iPhone 设置 → 通用 → VPN 与设备管理 → 找到你的 Apple ID 开发者证书 → 点**信任**
- 回到主屏打开 CueLine

### 第 5 步：开测
1. 首次启动有两篇示例稿，点开任意一篇
2. 模式选「语音跟读」→ 按播放 ▶ → 允许麦克风和语音识别权限
3. 对着 READ 线（黄线）正常朗读即可
4. iOS 26 设备：系统可能提示下载端侧语音模型（Wi-Fi 下一次，几十 MB）

> 签名 7 天过期：到期后连上 Mac 再按一次 Run 即可重装。

## 二、验收清单（按工作手册第 2 节）

- [ ] 导入稿件后直接进入跟读
- [ ] 正常语速连续朗读：当前行始终跟随
- [ ] 中途穿插即兴字句：原地等待，不抢跑；说回原稿紧跟着继续
- [ ] 停顿 2~5 秒：文本停住，恢复后继续
- [ ] 跳过一句/一段：重锚定到后续位置
- [ ] 读错一个词/同音字：不错位
- [ ] 观点重复的同义句：不来回抖动
- [ ] 滚动丝滑：无跳变、无抽搐

测不准时打开右上角听诊器图标（诊断面板），把「识别增量 / 游标 / 事件」截给 AI 调参。

## 三、构建命令（开发者）

```bash
xcodegen generate          # 修改 project.yml 后重新生成工程
# 引擎单元测试（在 Mac 上跑，不需要手机）
cd CueCore && swift test
# 编译（免签名验证）
xcodebuild build -project CueLine.xcodeproj -scheme CueLine \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO
```

## 四、项目结构

```
CueCore/           平台无关引擎包（纯 Swift，可移植 Mac/Windows）
  ├─ ScriptIndex.swift      归一化（全半角/繁简/数字读法）+ 拼音音近键 + 分词
  ├─ FollowEngine.swift     窄窗口局部对齐 + 算法性等待 + 特征短语重锚定 + 改写回退
  ├─ ScrollController.swift READ/FEATHER 双线平滑滚动（比例控制+动量）
  └─ Tests/                 19 项单元测试（穿插/跳读/同音字/噪声/抖动…）
CueLine/           iOS App（SwiftUI, iOS 17+）
  ├─ Voice/SpeechBackend.swift   SpeechAnalyzer(iOS 26+) / SFSpeechRecognizer 双路径
  ├─ Prompter/                   播放页、换行器、编排器、诊断面板
  ├─ Library/                    稿件库、编辑器（.txt/.md 导入）
  └─ Settings/                   参数预设、显示排版、镜像、隐私说明
references/        开源参考仓库（clone 而来，不入库）
```

## 五、开源许可

- [lelanddutcher/open-prompter](https://github.com/lelanddutcher/open-prompter)（MIT）：滚动控制器移植、SpeechAnalyzer/SF 双后端架构参考
- [sashamitrovich/Cue](https://github.com/sashamitrovich/Cue)（MIT）：增量 delta + 改写回退思路参考
- [Yukk1No/promptpad](https://github.com/Yukk1No/promptpad)（MIT）：音近匹配思路参考
- `1065483369-hub/tubuguai-teleprompter`（GPL-3.0）：仅参考算法思路，未并入代码

## 六、已知边界（1.0 之后的迭代项）

- `.docx` / `.pdf` 导入未含（先用粘贴或 .txt）
- 蓝牙遥控、PiP 悬浮、美颜：架构已留接口（P1/P2 迭代）
- 免费签名 7 天过期需重装；Mac / Windows 版待后续迭代
