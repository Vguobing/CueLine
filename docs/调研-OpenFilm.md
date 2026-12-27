# 调研：OpenFilm（openfilm.dev）美颜实现 + 自动剪辑可借鉴资料（2026-12-27）

> 范围：按用户指示只读调研官网 `/zh/`、文档、规范 `/zh/spec/`、GitHub 仓库 `openfilm/openfilm` 源码与 Issue，**未安装、未运行** OpenFilm。
> 目的：① 弄清它的美颜到底怎么实现、为什么看起来自然（对应待办一·1）；② 为后期「录完自动剪辑成片」收集可用的资料（对应待办一·2）。
> 说明：下文涉及时效信息（版本 0.5.8、Issue #722 等）均为 2026-12-27 查到的内容。

---

## 0. 一句话结论

- **OpenFilm** 是开源的「AI 视频智能体」桌面软件（MIT；macOS ARM64 / Windows x64 / Linux x64；`npx openfilm`，Node 22.2+ + ffmpeg）：影片 = 文件夹（`film.html` 时间线 + 镜头网页 `window.film.frame(t)` + `assets/`），四个编辑器（放映 / 剪辑 / 画布 / 调色），逐帧确定性渲染（最高 4K），可导出视频或把时间线交给剪映 / Final Cut Pro / Premiere / DaVinci Resolve。
- **它的美颜不是相机实时美颜，而是剪辑里的后期效果**：选中人像片段 →「实时美颜」→「开启人脸美颜」（v0.4.0 起；v0.5.8 加「美颜预设」）。
- 实现 = **视觉分析（MediaPipe Face Landmarker 478 关键点做皮肤/五官掩膜；可选 BiSeNet 人脸解析 ONNX 做语义皮肤区）+ WebGL 片元着色器合成（双边滤波磨皮 + 高低频分离回填毛孔 + 清晰 + 去瑕疵/匀肤 + 提亮/调色 + 几何微调）**。预览和导出走同一份着色器。
- **重要：OpenFilm 自己写明「These features do not implement a trained commercial beauty-camera pipeline or promise equivalent results」**（不是商业美颜相机管线，不承诺等效效果）；维护者实测磨皮 80 也「效果较轻」、美白牙齿 100 变化很小、去痘一度漏红痘印（PR #752 才修）。→ 它给了我们**正确方向 + 可抄的算法/掩膜做法**，但不能指望照搬就达到抖音观感。
- **自动剪辑方面可借的**：`film.html` 时间线格式思想（clip / 片段 / 音量 / 淡入淡出 / overrides）、词级时间戳的 WebVTT 规范（一行一条字幕、行内时间戳逐词定时、说话人标记、`::cue` 字幕样式与逐字动画）、口播去口头禅的正则词表、字幕/模板/滤镜/LUT/抠像（MODNet 等人像模型）与技能（skills）体系。OpenFilm 本体是 Node/WebGL 桌面架构，**不能直接塞进 iOS App**，可借规范、算法、模型和词表，在 iOS 上用 AVFoundation + Vision/CoreML/Metal 自建。

---

## 1. OpenFilm 是什么（对 CueLine 有用的部分）

| 项 | 内容 |
|---|---|
| 定位 | 「开源的 AI 视频智能体」：让 Claude Code / Codex / Cursor 等编程智能体写影片；人机实时协作同一部片子 |
| 核心模型 | 一部影片 = 一个网页文件夹：`film.html` 保存剪辑（轨道、片段、时间、CSS 样式）；每个镜头是一个网页，用 `window.film = { frame(t) }` 画出任意时刻画面（CSS / SVG / canvas / WebGL 都行）；`assets/` 放视频、音乐、配音、图片 |
| 编辑器 | **放映**（大屏看片、圈画指给智能体）、**剪辑**（完整时间线：片段/文字/字幕/配音/声音；可导出视频或交给 FCP/Premiere/DaVinci）、**画布**（白板构思）、**调色**（示波器/色轮/曲线、相机 Log 素材、`.cube` LUT） |
| 渲染 | 同一 `t` 永远同一画面（确定性），可并行逐帧渲染，最高 4K；预览什么样导出什么样 |
| 口播相关 | 官网「剪你的素材」列出：**剪口播**（「找出并剪掉口头禅和口误，让节奏紧凑」）、挑素材、字幕、调色、动态图形、图表、配音和音乐、卡点剪辑；官方技能有 `presenter-pip`（内容满屏 + 小窗人物口播）等 |
| 生态 | 社区滤镜/模板/素材（免费音乐、音效、转场、文字样式、贴纸、模板）；插件可接剪映 `jianying`、Descript、Cleanvoice（去口头禅）、OpusClip 等 |
| 平台/收费 | 开源 MIT，制作/编辑/渲染免费且本地完成；生成配音/音乐/图片时用你自己的第三方 API Key 或登录 OpenFilm 用积分 |
| 链接 | 官网 <https://openfilm.dev/zh/> · 文档 <https://openfilm.dev/zh/docs/> · 规范 <https://openfilm.dev/zh/spec/> · 仓库 <https://github.com/openfilm/openfilm> |

---

## 2. 美颜是怎么实现的（重点）

### 2.1 定位：剪辑里的「实时美颜」（后期处理，不是相机采集滤镜）

- 入口：剪辑（Cut）选中人像片段 →「实时美颜」→「开启人脸美颜」（v0.4.0 起）；v0.5.8 加「美颜预设」（PR #715：把一个片段调好的参数存成 `beauty-presets.json`，带 128×128 人脸缩略图，可一键套到其他片段；预设里含各参数 + 唇/腮红/眼影颜色 + quality + texture + protectGlasses）。另有滤镜库（<https://openfilm.dev/zh/community/filters/>）+ `.cube` LUT 导入。
- 参数通过 clip 的 CSS 自定义属性 `--of-beauty-*` 保存（预览、撤销、存档、导出同一份真相）。
- 处理发生在**解码后的源帧上**，预览可用较小分辨率，暂停帧 / 反向 seek / 导出会对相应帧单独分析；**帧不发送到任何服务**，全部本机推理。

### 2.2 三步管线

```
视频文件 → 逐帧解码 → 视觉分析（每帧独立；有缓存）
   ├─ MediaPipe Face Landmarker：人脸关键点（每帧最多 4 张脸）
   └─ （可选 semantic 模式）BiSeNet ResNet18 人脸解析：语义皮肤/五官区域
        ↓ 生成 皮肤掩膜 / 五官掩膜 / 妆容掩膜 / 人脸锚点
WebGL 片元着色器（vision-composite.mjs）：
   几何变形 warp → 磨皮/清晰/去瑕疵/匀肤/调色/上色 retouch
        ↓
预览帧 / 导出帧（同一份输出）
```

- 视觉推理用 MediaPipe WASM/GPU（失败回 CPU）与 ONNX Runtime；模型首次使用时下载（校验字节数与 SHA-256 后缓存到本地，之后离线可用）。
- 分析缓存按 源文件/时间戳/模型/参数/尺寸 区分；质量模式每帧都按自己的源时间分析，不跨帧复用（只有显式 fast preview 才最多复用 1/30 秒）。

### 2.3 视觉分析：皮肤 / 五官掩膜从哪来

**默认（landmark regions，quality=0）——`plugins/film/lib/vision-face.mjs`**

- 用 MediaPipe Face Landmarker 的 478 个关键点：
  - **皮肤掩膜**：按脸部椭圆轮廓关键点连成多边形（发际线方向做渐变羽化，上缘随头部倾斜抬升，保留脸颊/下巴），再用 `destination-out` 挖掉左右眼、嘴唇、眉毛 → 再 1px 模糊成柔和掩膜。
  - **五官掩膜**：嘴唇（嘴唇外圈 − 内圈）、眼白/眼球区、口腔（牙齿）、黑眼圈（下睑三条线合成）等。
  - **妆容掩膜**：腮红（苹果肌到耳侧的径向渐变斑）、眼影（睫毛到眉毛之间）、法令纹（鼻翼旁到嘴角的粗线）、眉毛区（提亮时让肤色也盖到眉下）。
  - **人脸锚点 anchors / marks**：脸中心、脸宽高、双眼中心、鼻尖、嘴角、颧骨、下颌、眉中心、鼻翼等，给几何变形用（最多 4 张脸）。
- **语义模式（quality=1，可选）**：BiSeNet ResNet18 人脸解析（`face-parse.onnx`，19 类）在每张脸的扩大方形裁切上推理：磨皮排除头发、眼镜、眉毛、眼睛、嘴唇；唇/眼/嘴掩膜改用语义区域；`protectGlasses`（默认 1）在检测到眼镜时减弱眼/鼻几何变形，并把眼镜像素排除出磨皮。

**用到的模型（`packages/openfilm/src/vision-models.mjs`、`models/vision/README.md`）**

| 模型 | 用途 | 大小 | 许可 | 来源 |
|---|---|---|---|---|
| `face.task`（MediaPipe Face Landmarker） | 人脸关键点（美颜核心） | 3.76 MB | Apache-2.0 | google-ai-edge/mediapipe |
| `face-parse.onnx`（BiSeNet ResNet18） | 语义人脸解析（可选） | 53 MB | MIT | github.com/yakhyo/face-parsing |
| `portrait.onnx`（MODNet） | 人像抠像（精细） | 13 MB | Apache-2.0 | ZHKKKe/MODNet |
| `person.tflite`（MediaPipe Selfie Segmenter） | 人像抠像（快速） | 0.25 MB | Apache-2.0 | mediapipe |
| `subject.onnx`（BiRefNet Lite） | 复杂主体抠像 | 98 MB | MIT | ZhengPeng7/BiRefNet |
| `refine.onnx`（ViTMatte Small） | 人像边缘细化 | 104 MB | Apache-2.0 | hustvl/ViTMatte |
| SAM 2.1 Tiny（5 个图） | 指定主体跟踪抠像 | 83 MB | Apache-2.0 | diffusionstudio/sam2.1-tiny |

### 2.4 着色器算法逐项（`plugins/film/lib/vision-composite.mjs` 的 `retouch()`）

1. **皮肤权重** = 皮肤掩膜 × 亮度门 × 饱和度门：`smoothstep(0.06,0.20, 亮度) × (1 − smoothstep(0.5,0.85, 最大通道差))` —— 把高饱和化妆品和很暗的头发（在脸部轮廓内）排除掉。
2. **磨皮 = 25 抽头双边滤波（保边）+ 高低频分离（保毛孔）**：
   - 5×5 = 25 个采样点，权重 `exp(−|ΔRGB|² × 48 − (x²+y²) × 0.28)` —— **颜色差得越多权重越小**（这就是「保边」：斑点和周围皮肤一起变平，但眼睛/眉毛/嘴唇边缘不糊）；采样半径按人脸宽度缩放：`reach = max(1, 脸宽像素 × (0.007 + 0.0165 × 磨皮强度))`；WebGL2 下用 mipmap 做更远采样。
   - 混合：`mix(原图, 双边结果, 磨皮强度 × 0.8)`。
   - **频率分离回填纹理**：用 4 邻域细模糊求 `micro = 原图 − 细模糊`（毛孔/细纹理），再 `+ micro × texture(默认 0.6) × 磨皮强度 × 0.65` —— 所以是「磨平大起伏、保留细毛孔」，不是整张糊掉。
3. **清晰 detail**：`+ detail × (原图 − 双边结果) × 0.7`（拿同一张平滑图做反差，和磨皮不打架）。
4. **去瑕疵 blemish / 匀肤 even**：在像素周围取 16 个点（两圈，半径 ≈ 脸宽 2.4%，权重按皮肤掩膜且排除亮度跳变处），投票判断「比周围更暗 / 更红」的点（痘印）→ 用周围肤色的平均色替换、保留纹理；大片自然腮红/阴影不处理。匀肤再把附近肤色统一（限幅 ±0.12，不压平纹理）。
5. **肤色与细节**：
   - 提亮 light：`1 − (1 − c) × (1 − light × 0.23)`（类似滤色，高光不爆）。
   - 暖 warm / 红润 rosy：加固定小偏移（`warm × (+0.055, +0.009, −0.025)`、`rosy × (+0.035, −0.006, +0.009)`）。
   - 高光保护 highlights：对很亮的皮肤压 12%。
   - 黑眼圈 darkCircles、牙齿美白 teeth（去饱和 + 提亮，只有亮且不饱和的才处理）、眼神光 eyeBright（暗瞳孔和睫毛不动）。
   - 上色：唇（0.48）、腮红（0.42）、眼影（0.55）——都用**保亮度混合**（只改色相/饱和度，保留皮肤纹理和光影）。
   - 法令纹 smileLines：用旁边更亮皮肤的色调替换暗线，保留毛孔。
6. **几何变形（脸型/五官微调，v0.4.0 就带）**：以**双眼连线为轴、宽高比校正**的局部坐标系；高斯衰减的局部推拉：瘦脸 slim / 下颌 jaw / 颧骨 / 下巴 chin / 小脸 / 额头 / 眉高 / 眼距 / 眼高 / 大眼 / 鼻 / 鼻翼 / 鼻长 / 嘴大小 / 嘴高 / 微笑等 17+ 项；**转头（侧脸）时自动减弱正脸变形，眼镜保护减少眼鼻变形**。

### 2.5 参数清单（`--of-beauty-*` CSS 属性，0–1，默认全 0）

`smooth`（磨皮）· `light`（提亮）· `warm` · `rosy` · `detail`（清晰）· `even`（匀肤）· `dark-circles` · `eye-bright` · `teeth` · `slim` · `jaw` · `chin` · `eyes` · `nose` · `lip` · `blush` · `shadow` · `blemish`（去瑕疵）· `highlights` · `smile-lines` · `small-face` · `cheekbones` · `forehead` · `eye-distance` · `eye-height` · `brow-height` · `nose-wing` · `nose-length` · `mouth-size` · `mouth-height` · `smile`；颜色 `lip-color / blush-color / shadow-color`；`quality`（0 关键点区域 / 1 语义区域）、`texture`（纹理保留，默认 0.6）、`protect-glasses`（默认 1）；`--of-vision-bypass: 1` 看原图。

### 2.6 性能与平台（OpenFilm 自己的说明）

- 视觉推理 GPU 优先、回退 CPU；质量模式每帧独立分析，不保证每台电脑 30fps；全质量主体提取明显慢于实时播放。
- 推理模型依赖全是 Apache-2.0 / MIT，没有商业 SDK、付费 API、Python 守护进程或需单独安装的本地服务；渲染、关键点、掩膜、几何变形、上色都在自家预览/导出 worker 里完成。

### 2.7 OpenFilm 自己承认的限制（很重要，别把它当「抖音级」答案）

- 模型 README 原文：**「These features do not implement a trained commercial beauty-camera pipeline or promise equivalent results.」**
- 维护者真机实测（Issue #722，v0.5.8 Windows，CC0 人像素材）：
  - 提亮、瘦脸：变化明显；
  - **磨皮开到 80：效果较轻**，主要是脸颊纹理变平；背景基本不变；
  - 淡化瑕疵开到 100：脸颊红痘印基本仍在（原因：当时只处理「比周围更暗」的点，红痘与周围亮度相近）→ PR #752 增加「比周围更红」判断 + 用周围肤色替换，保纹理，大片自然红晕不受影响；
  - 美白牙齿开到 100：变化很小；
  - 内置「自然」「人像」两个预设。
- 也就是说：**OpenFilm 的思路对，但它的效果也不是抖音水平**；它的价值在于开源、可读、思路完整（关键点掩膜 + 保边双边 + 频率分离 + 保留纹理 + 局部调色）。

---

## 3. CueLine 美颜能借鉴什么（对应待办一·1）

### 3.1 现状对比（V0.0.049 vs OpenFilm 做法）

| 环节 | CueLine V0.0.049 现在 | OpenFilm 做法 |
|---|---|---|
| 皮肤区域 | 只看颜色（YCbCr 色度窗口 + 亮度门 + 饱和度上限） | 人脸关键点多边形（椭圆轮廓挖掉眼/眉/唇、发际线渐变），可选 BiSeNet 语义分割（排除头发/眼镜/眉毛/眼睛/嘴唇） |
| 磨皮 | 可分离高斯模糊（会把纹理一起糊掉），混合系数只有 0.3（默认 30） | 25 抽头**双边滤波**（保边）+ **高低频分离回填毛孔**（texture 0.6），强度可到 1 |
| 清晰 | 非皮肤全锐化、皮肤 20%，与磨皮互相抵消一部分 | `+ detail × (原图 − 平滑图) × 0.7`，用同一张平滑图做反差 |
| 瑕疵/肤色 | 没有（只有简单美白曲线） | 去瑕疵 + 匀肤 + 提亮/暖/红润/高光保护/黑眼圈/牙齿/眼神光/唇腮红眼影 |
| 几何 | 没有 | 17+ 项（瘦脸/大眼/鼻/嘴/微笑…），双眼对齐 + 转头/眼镜保护 |
| 性能 | 1080p Metal 内核 3.29ms/帧（A17 Pro） | WebGL2，桌面端不保证 30fps |

### 3.2 可借鉴的要点（做法层面）

1. **先把「皮肤在哪」做准**：人脸关键点（iOS 可用 Vision `VNDetectFaceLandmarksRequest`，或 MediaPipe Face Landmarker 的 iOS 包 / CoreML 版）→ 椭圆皮肤区挖掉眼眉唇 + 发际线渐变；要更准可加人脸解析（BiSeNet / face-parsing）。
2. **磨皮改成保边 + 纹理回填**：双边（或导向滤波/表面模糊）+ 高低频分离回填细毛孔——这是「自然不塑料」的关键，比纯高斯更接近抖音观感。
3. **清晰单独处理**，别和磨皮互相抵消；**去瑕疵/匀肤/提亮/暖调**是「气色好」的重要组成（OpenFilm 的提亮和瘦脸是实测最明显的两项）。
4. **人脸对齐坐标系 + 转头/眼镜保护**：让不同距离、角度、戴眼镜都稳定。
5. **每帧分析要隔帧/降分辨率跑并缓存**：关键点/分割模型比着色器贵；预览可 30fps 每 2–3 帧检测一次 + 跟踪，导出/拍照全质量。

### 3.3 iOS 落地候选与难度初判（待核查、待实测）

- 技术候选：iOS Vision 人脸关键点 / 人像分割；CoreML 版 MediaPipe Face Landmarker 或 BiSeNet face-parsing（ONNX→CoreML 转换）；Metal 内核实现双边 + 频率分离 + 调色（我们有 `BeautyMetalKernel` 基础可扩）；Metal Performance Shaders 做高斯/双边。
- 难度初判：**中等偏高**。
  - 着色器算法本身移植不难（1–2 天量级）；
  - 难在 ①真机每帧预算：A17 Pro 现在 3.29ms/帧没多少余量，关键点检测/分割每帧几 ms~十几 ms，需要隔帧 + 复用掩膜；②调参：磨皮/清晰/提亮/去瑕疵比例要拿真人对抖音对照反复调；③「抖音级自然感」还涉及更高阶的皮肤质感/光影处理，**开源方案（含 OpenFilm）都不承诺等效**。
- 建议顺序（待用户拍板）：先做「关键点皮肤掩膜 + 双边磨皮 + 纹理回填 + 清晰重做」的小版本（V0.0.050 候选），真机与抖音同场景对照；不够自然再加提亮/匀肤/去瑕疵等。

---

## 4. 自动剪辑（对应待办一·2）能用的资料

### 4.1 影片 = 文件夹（`film.html` 时间线格式，可借的数据模型）

- 影片文件夹：`film.html`（时间线 + 样式）+ 镜头网页（`window.film.frame(t)`）+ `assets/`（视频素材、音乐、配音、图片、同名 WebVTT）。
- 时间线：`<section>` 是轨道（可 `hidden` / `muted` / `locked`）；clip 是 `<iframe>`（页面）、`<video>`、`<img>`、`<audio>`；`#t=in,out` 裁片段；`at` 起点、`speed` 0.1–100、`reverse`、`volume`、`muted`、`disabled`；`overrides` 存人工修改（文字/样式/位移/缩放/旋转/逐字动画 `split`、`fade`、`volume` 音量点）。
- 确定性：同一 `t` 必须同一画面（帧是 `t` 的函数），可并行逐帧渲染 4K、可运动模糊；页面时钟、`Math.random`、CSS 动画都被宿主固定到 `t`。
- 声音：页面的每个声音都是 clip（`<audio>` 或 `<video>` 自带音轨）；多轨混合由宿主完成，支持 `fade`、`volume` 时间点（立方根插值 + ease-in/out）、嵌套影片。
- 对 CueLine：不需要照搬网页渲染，但「**剪辑决策表**」的思想可借——保留段/删掉段/裁剪点/变速/音量/淡入淡出/字幕/贴纸/转场/BGM 全是数据，渲染层（iOS 用 AVFoundation + Core Image + Metal）按数据出片。

### 4.2 剪口播 / 字幕 / 词级时间（最相关的现成资料）

- 官网：**剪口播** =「找出并剪掉口头禅和口误，让节奏紧凑」（「剪你的素材」区）；另外有挑素材、字幕、配音和音乐、卡点剪辑。
- **词级时间戳规范（WebVTT）**：每个声音/视频旁放同名 `.vtt`（`assets/vo/1.wav` → `assets/vo/1.vtt`），一行一条 cue（字幕），行内时间戳给每个词定时，`<v>` 标说话人；翻译放旁边 `1.<lang>.vtt`；开头写 `NOTE Each cue is one subtitle...` 则每条 cue 原样当一条字幕。编辑器字幕按 clip 的 `at`、`#t=` 片段和 `speed` 定位。
- **字幕轨**：`<track kind="captions" src="…vtt">` 类型轨道，或 clip 文本行；外观用 WebVTT `STYLE` 的 `::cue` / `::cue(#id)` / `::cue(.em)` / `:past` / `:future`，可加 `@keyframes` 做逐字动画。
- **口头禅/填充词词表（现成可直接参考）**：
  - `plugins/film/server/captions.mjs`：`FILLER = /(^|[\s，,、。.！!？?])(?:嗯|呃|额|uh|erm|mm+|hmm+|mhm)(?=$|[\s，,、。.！!？?])[，,、]?/giu` —— 中英文填充词（嗯/呃/额/uh/erm/mm/hmm/mhm），字幕里直接删。
  - `packages/openfilm/studio/server/subtitle-segments.mjs`：`FILLERS = ['嗯','呃','额','uh','um','erm','mm','mmm','hmm','mhm']`。
  - 去口头禅/口误还可用插件接 Cleanvoice（「去掉口头禅、结巴、长停顿、口头杂音、噪音、回声，音量拉平」）、Descript、剪映（`jianying` 插件）。
- 音频时间数据（beats、onsets、word timings）按「数据而非 API」预写入文件，页面在 `ready` 读取——卡点剪辑也依赖这些数据。

### 4.3 模板 / 滤镜 / 调色 / 抠像 / 导出（后期自动成片会用到的积木）

- **模板与社区素材**：音乐、音效、转场、特效、文字样式、贴纸、模板；示例项目可直接学习和修改；滤镜库页面（`/zh/community/filters/`）写明免费商用。
- **调色**：示波器、色轮、曲线、相机 Log 素材、`.cube` / `.ctf` / `.clf` LUT、稳定 `--of-stabilize`（1–100，最多放大 1.25 倍）、暗角/颗粒/锐化/清晰度等；调色参数也能做关键帧。
- **抠像**：`--of-cutout`（0 快速人像 Selfie Segmenter / 1 精细人像 MODNet（默认）/ 2 复杂主体 BiRefNet / 3 绿幕色度键 / 4 边缘细化 ViTMatte / 5 指定主体跟踪 SAM2），带边缘柔化 `edge`、收缩 `shrink`、去溢色 `despill`。
- **导出**：剪辑编辑器可直接导出视频，或把时间线带到 Final Cut Pro / Premiere Pro / DaVinci Resolve；`openfilm film render` CLI 可并行渲染 4K。
- **技能体系**：`skills/openfilm/SKILL.md` 让任意能跑命令的智能体按同一套说明写 `film.html`；官方/社区技能 = 普通文件夹（SKILL + 说明），可分享。

### 4.4 为什么不能直接搬进 CueLine

- OpenFilm 是桌面端 Electron/Node（`npx openfilm`，需 Node 22.2+ 与 ffmpeg）+ WebGL 浏览器渲染 + WASM/ONNX 推理；iOS App 里没有 Node/Chromium。
- 能借的是：**规范思想**（film.html 时间线、WebVTT 词级时间、caption track、overrides、确定性帧）、**正则/词表**（填充词）、**算法参考**（美颜/抠像/调色/稳定）、**开源模型**（MediaPipe/MODNet/BiSeNet 等，Apache-2.0/MIT，可在 iOS 上转 CoreML 或 MediaPipe iOS 包运行）、**模板/滤镜的思路与社区规范**。
- CueLine 自动剪辑的 iOS 路径（后续讨论）：录制文件 → 端侧语音识别（已有 Speech 框架）出词级时间戳 → 规则/模型找口头禅、口误、长停顿 → 生成剪辑决策表（保留/删除段、字幕、BGM、转场、花字模板）→ AVFoundation `AVMutableComposition` + Core Image/Metal 渲染成片；重渲染/模板套用可参考 OpenFilm 的「数据即剪辑」。

### 4.5 对 CueLine 的启发（待讨论）

1. 先把「词级时间戳 + 填充词/口误规则」做成纯 Swift 引擎（放 CueCore，可单测），这是自动剪辑的大脑；
2. 模板用 JSON/数据描述（字幕样式、位置、动画、BGM、转场、片头片尾），用户可换模板；
3. 录音到成片全链路本地完成（隐私 + 不依赖网络），正好延续 CueLine「本地优先」；
4. 开源模型（人像抠像 MODNet、人脸解析 BiSeNet、人脸关键点 MediaPipe）可作为 iOS CoreML 候选，但都要真机测性能。

---

## 5. 关键源码文件索引（GitHub `openfilm/openfilm`）

| 文件 | 内容 |
|---|---|
| `packages/openfilm/models/vision/README.md` | 模型清单/许可/限制（含「不承诺等效商业美颜」原文） |
| `packages/openfilm/src/vision-models.mjs` | 各模型下载地址、字节数、SHA-256、许可 |
| `packages/openfilm/src/vision-config.mjs` | 31 个美颜参数键、默认值、`--of-beauty-*` 属性映射、缓存键 |
| `plugins/film/lib/vision-analyzer.mjs` | 每帧分析调度：MediaPipe FaceLandmarker / ImageSegmenter、BiSeNet parse、缓存 |
| `plugins/film/lib/vision-face.mjs` | 关键点 → 皮肤/唇/眼/牙/黑眼圈/腮红/眼影/法令纹/眉掩膜 + 人脸锚点 |
| `plugins/film/lib/vision-composite.mjs` | WebGL 着色器：几何变形 warp + retouch（双边磨皮、频率分离、清晰、去瑕疵/匀肤、调色、上色） |
| `plugins/cut/src/components/VideoEffectsSection.tsx`、`plugins/cut/test/video-effects.test.mjs` | 剪辑里「实时美颜」面板与保存行为 |
| `packages/openfilm/studio/server/beauty-presets.mjs` | 美颜预设（保存/读取） |
| `plugins/film/server/captions.mjs`、`packages/openfilm/studio/server/subtitle-segments.mjs` | 字幕/词级时间、填充词正则与集合 |
| `plugins/film/SPEC.md`（= 官网 `/zh/spec/`） | `film.html` 完整规范（含 `--of-beauty-*`、`--of-cutout-*`、`--of-lut`、WebVTT 等） |
| `plugins/film/skills/film/SKILL.md`、`plugins/cut/skills/cut/SKILL.md` | 智能体写影片/剪辑的技能说明 |
| `skills/openfilm/SKILL.md`、`packages/openfilm/src/skills.mjs` | 技能入口 |

## 6. 来源链接

- 官网中文首页：<https://openfilm.dev/zh/>
- 文档：<https://openfilm.dev/zh/docs/> · 规范：<https://openfilm.dev/zh/spec/> · 社区滤镜：<https://openfilm.dev/zh/community/filters/>
- GitHub：<https://github.com/openfilm/openfilm>（Issue #722「美颜」：<https://github.com/openfilm/openfilm/issues/722>；PR #715「美颜预设」：<https://github.com/openfilm/openfilm/pull/715>）
- 模型：MediaPipe Face Landmarker（<https://github.com/google-ai-edge/mediapipe>）、face-parsing（<https://github.com/yakhyo/face-parsing>）、MODNet（<https://github.com/ZHKKKe/MODNet>）、BiRefNet（<https://github.com/ZhengPeng7/BiRefNet>）、ViTMatte（<https://github.com/hustvl/ViTMatte>）
