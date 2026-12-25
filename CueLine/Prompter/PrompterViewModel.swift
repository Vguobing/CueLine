import SwiftUI
import UIKit
import AVFoundation
import Speech
import CueCore

/// 提词编排器：引擎（游标）+ 语音后端（输入）+ 滚动控制器（输出）三合一。
/// 单一游标驱动（PRD 0.3 第 3 条）：语音跟读 / 固定速度 / 手动共用同一 offset。
@MainActor
@Observable
final class PrompterViewModel {
    enum Mode: String, CaseIterable, Identifiable {
        case voice = "语音跟读"
        case fixed = "固定速度"
        case manual = "手动"
        var id: String { rawValue }
    }

    let script: ScriptItem
    private(set) var scriptIndex: ScriptIndex
    private(set) var engine: FollowEngine
    private var backend: SpeechBackend?
    private var lastCumulative = ""
    /// 滚动偏移镜像（诊断 / UI 测试探针用；SwiftUI 视图不再读它，避免每帧重绘）
    var scrollOffset: CGFloat = 0
    /// 画布（UIKit，UIScrollView 原生手势）——由 attachCanvas 注入
    private weak var canvas: PrompterCanvasView?
    /// Phase 1 丝滑引擎：临界阻尼弹簧（跟读 / 跳转吸附共用）
    private var physics = FollowSpring(omega: 20)
    /// 跳转 / 松手吸附时的目标（nil = 跟读连续目标）
    private var snapTarget: CGFloat?
    /// 帧驱动：CADisplayLink（60/120Hz，替代 30fps Timer）
    private var displayLink: CADisplayLink?
    /// 稿子 token 级键序列（FollowMatcher 稿件侧输入，init/reload 时取自 ScriptIndex.tokenKeys）。
    /// 与 scriptIndex.tokens 一一对应：下标即 token 下标（中文逐字 / 英文整词 / 数字逐位），
    /// 与 engine.cursor 同一口径——不能按字符数键，否则英文单词/数字会让游标错位。
    private var scriptKeys: [String] = []
    /// 手动跳转后的保持期：期间跟读不推进（防止「回到开头」被声源立即拉回）
    private var holdUntil: Date?
    /// 手动跳转（回到开头 / 跳到末尾 / 重置）后的保持期秒数：
    /// 与 FollowEngine 手动接管的 8 秒单调保持期口径一致（工作手册：8 秒）
    private static let jumpHoldInterval: TimeInterval = 8
    /// 画布渲染签名（变化才推送，避免每帧重建）
    private var layoutRevision = 0
    private var lastCanvasSignature = CanvasSignature()
    private var lastProbeLabel = ""
    private struct CanvasSignature: Equatable {
        var layoutRev = -1
        var cursorLine = -1
        var showBar = true
        var readBoundary = -1
        var running = false
    }

    // MARK: UI 状态
    var mode: Mode = .voice
    var isRunning = false
    /// 播放键状态：匀速自动滚动中（独立于语音跟读 isRunning；跟读开关不会改变它，反之亦然）
    private(set) var isAutoScrolling = false
    var state: FollowState = .waiting
    var statusMessage = ""
    var isEngineActive = false // 语音后端是否已启动
    var isVoicePreparing = false // 语音链路准备中（模型下载 / tap 安装）
    /// 用户意图：跟读一旦开启就固定常驻，只有用户手动关闭或离开页面才置 false
    private var userWantsVoice = false
    var micLevel: Float = 0    // 麦克风音量（0~1，可视化「声音有没有进来」）
    var permissionDenied = false // 权限被拒时显示「去设置」按钮
    var toast: String = ""     // 短提示（如「语音跟踪已开启」，1.6 秒自动消失）
    private var toastTask: Task<Void, Never>?
    private var isStartingVoice = false // 异步启动中去重
    /// 等权限期间的启动任务与代数：stopVoice 使代数 +1 并取消任务，
    /// 过期的权限回调看到代数不匹配就直接放弃（不启动后端、不碰状态）
    private var startVoiceTask: Task<Void, Never>?
    private var startVoiceGeneration = 0
    /// SFSpeechRecognizer 连续启动失败计数：成功启动（started==true 或 onReady）归零，
    /// 连续失败达到 maxSFStartFailures 就停止自动重试（否则 handleError 每 1.5s 重连会无限循环）
    private var sfStartFailureCount = 0
    private static let maxSFStartFailures = 4

    func showToast(_ text: String) {
        toast = text
        toastTask?.cancel()
        #if DEBUG
        // UI 测试模式延长存活时长，便于自动化断言
        let lifetime: Duration = VoiceTestHarness.isUITestMode ? .seconds(10) : .seconds(1.6)
        #else
        let lifetime: Duration = .seconds(1.6)
        #endif
        toastTask = Task {
            try? await Task.sleep(for: lifetime)
            if !Task.isCancelled { toast = "" }
        }
    }

    /// 游标当前所在行（诊断面板用）
    var lineOfCursor: Int { cursorLineIndex() }

    // MARK: 布局参数（显示设置面板 / 设置页可调，key 与 SettingsView @AppStorage 同名）
    var fontSize: CGFloat = 33             // 「fontSize」QCam 默认字号 33
    var lineHeightRatio: CGFloat = 1.15    // 「lineHeightRatio」QCam 默认行高 1.15
    /// 「textMargin」左右合计边距占浮窗宽度的比例（QCam 面板显示「边距 10%」）
    var textMargin: CGFloat = 0.10
    var textAlign: TextAlign = .left       // 「textAlign」对齐方式（左/中/右）
    var readLineFraction: CGFloat = 0.56   // 锚点行在画布高度的位置（QCam 实测 ≈56%）
    var featherFraction: CGFloat = 0.13    // FEATHER 区高度比例
    /// 「autoSpeed」固定速度 pt/s：档位 13 × 6 = 78 pt/s（QCam 默认档位 13，适合朗读的 60~100 区间）
    var autoSpeed: CGFloat = 78
    var mirrorH = false
    var mirrorV = false

    // MARK: 布局缓存
    private(set) var breakResult: LineBreaker.Result?
    private(set) var viewportSize: CGSize = .zero
    /// 安全区顶部高度（隐藏系统状态栏后，状态行画在这片区域里，与灵动岛同一行）
    private(set) var safeAreaTop: CGFloat = 44
    /// 状态行高度：至少 28pt（无刘海设备也要放得下一行文字）
    var statusAreaHeight: CGFloat { max(safeAreaTop, 28) }

    // MARK: 浮窗（QCam 式）
    var panelSize: CGSize = CGSize(width: 414, height: 308)
    /// 用户拖把手造成的下移量 0...180pt（「panelTopOffset」位置记忆，重启后保留）
    var panelTopOffset: CGFloat = 0
    /// 浮窗最小顶部位置：状态行下方 6pt（QCam 实测浮窗顶 y≈65pt = 59 + 6）
    var panelTopMin: CGFloat { statusAreaHeight + 6 }
    /// 浮窗二维定位（上 + 左，拖把手调节，无障碍框=视觉框）
    var panelTopPadding: CGFloat { panelTopMin + panelTopOffset }
    var panelLeadingPadding: CGFloat = 8
    var panelDragBase: CGSize?
    /// 展开面板（工具条上方设置行）占用高度：防止展开后与底部录制栏/标签栏遮挡
    private(set) var expandedPanelReserve: CGFloat = 0
    /// 「panelOpacity」浮窗不透明度（默认 80%，QCam 同款）
    var panelOpacity: CGFloat = 0.80
    /// 「panelHeightLevel」提词器高度档位：0 小 / 1 中 / 2 大（默认大）
    var panelHeightLevel: Int = 2

    // MARK: 提词台模式（全屏黑底大字，不改写用户保存的显示设置）
    private(set) var isStageMode = false
    /// 提词台画布上下留白：上避开橙点/收起键，下避开亮度滑杆/工具条
    var stageTopInset: CGFloat { statusAreaHeight + 44 }
    var stageBottomInset: CGFloat { 150 }

    private(set) var diagnostics: DiagnosticsSnapshot?

    init(script: ScriptItem, preset: String) {
        let index = ScriptIndex(rawText: script.content)
        self.script = script
        self.scriptIndex = index
        self.engine = FollowEngine(script: script.content, params: TuningParams.preset(named: preset))
        // 稿件键必须与 engine.cursor 同一口径（token 下标域）：直接取 ScriptIndex.tokenKeys
        self.scriptKeys = index.tokenKeys
    }

    // MARK: - 排版（提词台模式用独立的大字参数，不改写用户保存的设置）

    /// 提词台模式字号：按屏宽放大（430pt 宽 ≈ 47pt），夹在 40...68
    var stageFontSize: CGFloat { max(40, min(68, viewportSize.width * 0.11)) }
    var effectiveFontSize: CGFloat { isStageMode ? stageFontSize : fontSize }
    var effectiveLineHeightRatio: CGFloat { isStageMode ? 1.2 : lineHeightRatio }
    /// 行高（pt）= 字号 × 行高倍数；显示设置面板与画布共用同一口径
    var lineHeight: CGFloat { effectiveFontSize * effectiveLineHeightRatio }
    var effectiveTextMargin: CGFloat { isStageMode ? 0.08 : textMargin }
    /// 文字左右内边距（pt）：浮窗宽度 × 左右合计边距 / 2（最小 2pt）
    var textInsetX: CGFloat {
        let width = isStageMode ? viewportSize.width : panelSize.width
        return max(2, width * effectiveTextMargin / 2)
    }

    // MARK: - 布局

    /// 重新计算浮窗/画布几何（全屏坐标系：size 为整屏尺寸，safeTop 为顶部安全区高度）
    func updateLayout(size: CGSize, safeTop: CGFloat) {
        // 布局抖动取证：记录任何实质性尺寸变化
        if viewportSize != .zero,
           abs(size.width - viewportSize.width) > 0.5 || abs(size.height - viewportSize.height) > 0.5 {
            print("[CueLine] 布局尺寸变化: \(viewportSize) → \(size)")
        }
        viewportSize = size
        safeAreaTop = safeTop
        // QCam 规格：浮窗近全宽（左右各留 8pt，上限 560）、顶部紧贴状态行下方、高度按档位（默认大 ≈ 屏高 33%）
        panelSize = CGSize(width: min(max(1, size.width - 16), 560),
                           height: panelHeight(for: panelHeightLevel))
        panelLeadingPadding = max(0, (size.width - panelSize.width) / 2)
        clampPanelTopOffset()
        rebuildBreakResult()
        pinOffsetToTarget()
    }

    /// 浮窗高度档位 → 实际高度（大/中/小）
    private func panelHeight(for level: Int) -> CGFloat {
        let ratio: CGFloat
        switch level {
        case 0: ratio = 0.21
        case 1: ratio = 0.27
        default: ratio = 0.33
        }
        let h = viewportSize.height > 0 ? viewportSize.height : 932
        return max(160, min(h * ratio, 460))
    }

    /// 浮窗最多能往下拖多少（0...180pt，且保证工具条/展开面板不压到底部录制栏与标签栏）
    private func maxPanelTopOffset() -> CGFloat {
        // 预留：底部录制栏 + 标签栏/安全区（~230，含余量）、面板下工具条（~66）、展开面板行
        let bottomReserve: CGFloat = 230 + 66 + expandedPanelReserve
        let available = viewportSize.height - bottomReserve - panelSize.height - panelTopMin
        return max(0, min(180, available))
    }

    private func clampPanelTopOffset() {
        panelTopOffset = max(0, min(maxPanelTopOffset(), panelTopOffset))
    }

    /// 展开的面板多了几行设置：通知 VM 腾出底部空间（面板可能被顶回上方，避免遮挡录制栏）
    func setExpandedPanelReserve(_ height: CGFloat) {
        let clamped = max(0, height)
        guard abs(clamped - expandedPanelReserve) > 0.5 else { return }
        expandedPanelReserve = clamped
        clampPanelTopOffset()
    }

    /// 字号即时调整（显示设置面板 −/＋ 按钮，步进 1）
    func setFontSize(_ size: CGFloat) {
        let clamped = max(18, min(44, size.rounded()))
        guard clamped != fontSize else { return }
        fontSize = clamped
        UserDefaults.standard.set(Double(clamped), forKey: "fontSize")
        typographyChanged()
    }

    /// 行高倍数调整（默认 1.15，步进 0.05，范围 1.0...2.0）
    func setLineHeightRatio(_ ratio: CGFloat) {
        let clamped = max(1.0, min(2.0, (ratio * 20).rounded() / 20))
        guard abs(clamped - lineHeightRatio) > 0.001 else { return }
        lineHeightRatio = clamped
        UserDefaults.standard.set(Double(clamped), forKey: "lineHeightRatio")
        typographyChanged()
    }

    /// 边距调整（左右合计占比，默认 10%，步进 1%，范围 0...30%）
    func setTextMargin(_ margin: CGFloat) {
        let clamped = max(0.0, min(0.30, (margin * 100).rounded() / 100))
        guard abs(clamped - textMargin) > 0.0005 else { return }
        textMargin = clamped
        UserDefaults.standard.set(Double(clamped), forKey: "textMargin")
        typographyChanged()
    }

    /// 对齐方式（左/中/右）：不改断行，但刷新画布渲染签名并重新吸附锚点
    func setTextAlign(_ align: TextAlign) {
        guard align != textAlign else { return }
        textAlign = align
        UserDefaults.standard.set(align.rawValue, forKey: "textAlign")
        layoutRevision += 1
        pinOffsetToTarget()
    }

    /// 字号 / 行高 / 边距变化后：重排断行 → 立即生效 → 锚点自洽
    private func typographyChanged() {
        rebuildBreakResult()
        pinOffsetToTarget()
    }

    /// 外部（设置页）改动滚动速度
    func setAutoSpeed(_ speed: CGFloat) {
        let clamped = max(6, min(180, speed))
        guard abs(clamped - autoSpeed) > 0.001 else { return }
        autoSpeed = clamped
    }

    /// 外部（设置页）改动滚动柔缓度（滑杆 0.06…0.5，默认 0.13）→ 临界阻尼弹簧自然频率 omega。
    /// 映射 omega = clamp(2.6 / feather, 6, 36)：feather = 0.13 → omega = 20（与 Phase 1 硬编码一致）；
    /// 柔缓度越大越柔缓（omega 越小），越小越紧贴（omega 越大）。
    func setFeatherFraction(_ value: CGFloat) {
        let clamped = max(0.06, min(0.5, value))
        if abs(clamped - featherFraction) > 0.001 {
            featherFraction = clamped
            UserDefaults.standard.set(Double(clamped), forKey: "featherFraction")
        }
        physics.omega = min(36, max(6, 2.6 / featherFraction))
    }

    /// 外部（设置页）改动锚点位置（滑杆 35%…70%，默认 0.56）：当前朗读行固定在画布高度的比例。
    /// 改后立即 pinOffsetToTarget 重新吸附（锚点高度变了，当前行要对到新位置）。
    func setReadLineFraction(_ value: CGFloat) {
        let clamped = max(0.35, min(0.70, (value * 100).rounded() / 100))
        guard abs(clamped - readLineFraction) > 0.0005 else { return }
        readLineFraction = clamped
        UserDefaults.standard.set(Double(clamped), forKey: "readLineFraction")
        pinOffsetToTarget()
    }

    /// 滚动速度档位（QCam 为 − 13 ＋：1...30 档，默认 13；每档 6 pt/s → 默认 78 pt/s）
    var speedLevel: Int { max(1, min(30, Int((autoSpeed / 6).rounded()))) }

    func adjustSpeedLevel(_ delta: Int) {
        let newLevel = max(1, min(30, speedLevel + delta))
        guard newLevel != speedLevel else { return }
        autoSpeed = CGFloat(newLevel * 6)
        UserDefaults.standard.set(Double(autoSpeed), forKey: "autoSpeed")
    }

    /// 是否有稿可滚（稿件超过一屏）——播放键 / 滚动速度面板据此启用
    var canScroll: Bool { maxOffset() > 0.5 }

    /// 浮窗不透明度（默认 80%，步进 5%，范围 30%...100%）
    func setPanelOpacity(_ value: CGFloat) {
        let clamped = max(0.30, min(1.0, (value * 20).rounded() / 20))
        guard abs(clamped - panelOpacity) > 0.001 else { return }
        panelOpacity = clamped
        UserDefaults.standard.set(Double(clamped), forKey: "panelOpacity")
    }

    /// 提词器高度档位（大/中/小）
    func setPanelHeightLevel(_ level: Int) {
        let clamped = max(0, min(2, level))
        guard clamped != panelHeightLevel else { return }
        panelHeightLevel = clamped
        UserDefaults.standard.set(clamped, forKey: "panelHeightLevel")
        guard viewportSize != .zero else { return }
        panelSize = CGSize(width: panelSize.width, height: panelHeight(for: clamped))
        clampPanelTopOffset()
        typographyChanged()
    }

    /// 拖把手移动浮窗（只上下移动，左右固定居中；往下最多约 180pt，往上到顶不可再上）
    func movePanel(by translation: CGSize) {
        if panelDragBase == nil {
            panelDragBase = CGSize(width: panelLeadingPadding, height: panelTopOffset)
        }
        guard let base = panelDragBase else { return }
        panelTopOffset = max(0, min(maxPanelTopOffset(), base.height + translation.height))
    }

    /// 进入 / 退出提词台模式：用同一套滚动引擎，只是换大字号全屏排版（不改写用户设置）
    func setStageMode(_ on: Bool) {
        guard isStageMode != on else { return }
        isStageMode = on
        rebuildBreakResult()
        pinOffsetToTarget()
    }

    func applyFontSize() {
        guard viewportSize != .zero else { return }
        rebuildBreakResult()
        pinOffsetToTarget()
    }

    private func rebuildBreakResult() {
        let font = UIFont.systemFont(ofSize: effectiveFontSize, weight: .semibold)
        let width = isStageMode ? viewportSize.width : panelSize.width
        let usable = max(1, width - textInsetX * 2)
        breakResult = LineBreaker.breakLines(script: scriptIndex, font: font, maxWidth: usable)
        layoutRevision += 1
    }

    func changePreset(_ preset: String) {
        engine.params = TuningParams.preset(named: preset)
    }

    /// 画布可见高度（面板高 − 把手 16 − 底部薄边 8；提词台模式 = 整屏高减上下留白）
    var canvasHeight: CGFloat {
        isStageMode ? max(1, viewportSize.height - stageTopInset - stageBottomInset) : panelSize.height - 16 - 8
    }

    func maxOffset() -> CGFloat {
        // 标准滚动：文字总高减可见高，能滚到「最后一行在框底」（看到结尾）
        guard let br = breakResult, !br.lines.isEmpty else { return 0 }
        return max(0, CGFloat(br.lines.count) * lineHeight - canvasHeight)
    }

    /// 当前阅读行在画布内的锚点位置（QCam 实测 ≈ 画布高 56%；全 App 唯一口径）
    func readLineOffset() -> CGFloat { canvasHeight * readLineFraction }

    /// 当前阅读行（离散目标 / 高亮条 / 已读分界共用）。
    /// 游标语义是「下一个未读 token」：游标落在哪一行，阅读行就是哪一行
    /// （游标正好在行首 = 上一行刚读完，阅读行已经是新的一行，与 continuousTargetOffset
    /// 在该点的取值 anchorOffset(新行) 完全一致）。
    /// ⚠️ 不能取 cursor−1：游标在行首时会返回上一行，导致松手吸附/跳转比用户停的位置少一行。
    private func cursorLineIndex() -> Int {
        guard let br = breakResult, !br.lines.isEmpty, !scriptIndex.tokens.isEmpty, engine.cursor > 0 else { return 0 }
        let tokenIdx = max(0, min(engine.cursor, scriptIndex.tokens.count - 1))
        return br.lineOfToken[tokenIdx]
    }

    /// 游标 → 滚动目标（离散）：让当前阅读行顶部停在锚点（开头 clamp 0，第一行贴顶）
    func targetOffset() -> CGFloat {
        guard let br = breakResult, !br.lines.isEmpty else { return 0 }
        return ScrollTarget.anchorOffset(line: cursorLineIndex(), lineHeight: lineHeight,
                                         anchorY: readLineOffset(), maxOffset: maxOffset())
    }

    /// 游标 → 滚动目标（连续，Phase 1 丝滑引擎）：行号 + 行内进度 → 偏移。
    /// 游标在行内每前进一个字，滚动目标就连续前移一点（不再一行一跳）。
    func continuousTargetOffset() -> CGFloat {
        guard let br = breakResult, !br.lines.isEmpty, !scriptIndex.tokens.isEmpty else { return 0 }
        let cursor = engine.cursor
        guard cursor > 0 else { return 0 }
        let t = min(cursor - 1, scriptIndex.tokens.count - 1)
        let line = br.lineOfToken[t]
        let first = br.lines[line].first ?? 0
        let last = br.lines[line].last ?? first
        let span = max(1, last - first + 1)
        let progress = CGFloat(t - first + 1) / CGFloat(span)
        return ScrollTarget.continuousOffset(line: line, progress: progress, lineHeight: lineHeight,
                                             anchorY: readLineOffset(), maxOffset: maxOffset())
    }

    // MARK: - 每帧驱动（CADisplayLink，60/120Hz）

    /// 弱引用代理：CADisplayLink 会强引用 target——直接指向 VM 会形成
    /// VM → displayLink → VM 引用环（旧 VM 永不释放、链接永不停）。
    /// 经代理弱引用 VM；VM 释放后下一帧自动 invalidate，链接不会空转。
    @MainActor
    private final class DisplayLinkProxy: NSObject {
        weak var target: PrompterViewModel?
        @objc func handleFrame(_ link: CADisplayLink) {
            guard let target else {
                link.invalidate()
                return
            }
            target.tick(now: Date())
        }
    }

    private var displayLinkProxy: DisplayLinkProxy?

    /// 启动帧驱动（CADisplayLink，ProMotion 上跑 120Hz）。
    /// 每帧只做：同步渲染签名（变了才推）→ 物理迭代 → 写画布 offset。
    /// SwiftUI 视图不再每帧重算（画布是 UIKit）。
    func startTicking() {
        guard displayLink == nil else { return }
        let proxy = DisplayLinkProxy()
        proxy.target = self
        let link = CADisplayLink(target: proxy, selector: #selector(DisplayLinkProxy.handleFrame(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        displayLink = link
        displayLinkProxy = proxy
        lastTickDate = nil
    }

    func stopTicking() {
        displayLink?.invalidate()
        displayLink = nil
        displayLinkProxy = nil
    }

    /// 需要帧驱动时确保启动（跳转吸附 / 松手吸附 / 自动滚动 / 语音跟读）
    private func ensureTicking() {
        if displayLink == nil { startTicking() }
    }

    func tick(now: Date) {
        guard breakResult != nil, viewportSize != .zero else { return }
        syncCanvasRenderState()
        if probeUpdatePending { updateProbeLabelIfNeeded() }

        let interacting = canvas?.isUserInteracting ?? false
        if !interacting {
            let maxOff = maxOffset()
            let dt = frameDelta(now: now)
            if isAutoScrolling {
                // 播放键：按滚动速度匀速自动下滚（复用 Mode.fixed 的 autoSpeed 公式，与语音跟读开关互相独立）
                if maxOff <= 0.5 {
                    stopAutoScroll()
                } else {
                    let next = ScrollTarget.clamp(physics.offset + autoSpeed * CGFloat(dt), maxOffset: maxOff)
                    physics.reset(offset: next)
                    presentOffset(next)
                    // 固定速度也推进游标（共用同一游标）
                    syncCursorFromOffset()
                    if next >= maxOff - 0.01 {
                        stopAutoScroll() // 滚到底：自动暂停
                    }
                }
            } else {
                switch mode {
                case .voice where isRunning || snapTarget != nil:
                    let target = snapTarget ?? continuousTargetOffset()
                    physics.step(to: target, dt: dt, maxOffset: maxOff)
                    presentOffset(physics.offset)
                    if snapTarget != nil, physics.isSettled(at: target) {
                        snapTarget = nil
                    }
                case .fixed where isRunning:
                    let next = ScrollTarget.clamp(physics.offset + autoSpeed * CGFloat(dt), maxOffset: maxOff)
                    physics.reset(offset: next)
                    presentOffset(next)
                    // 固定速度也推进游标（共用同一游标）
                    syncCursorFromOffset()
                default:
                    break
                }
            }
        }

        // 诊断快照与状态 1Hz 更新（不再每帧加锁复制事件，减负）
        if now.timeIntervalSince(lastVerifyLog) >= 1 {
            lastVerifyLog = now
            syncStateForUI()
            print("[CueLine-VERIFY] cursor=\(engine.cursor)/\(scriptIndex.tokens.count) offset=\(Int(scrollOffset)) maxOff=\(Int(maxOffset())) lines=\(breakResult?.lines.count ?? -1) target=\(Int(snapTarget ?? continuousTargetOffset())) readLine=\(Int(readLineOffset())) panelH=\(Int(panelSize.height)) lh=\(Int(lineHeight)) state=\(state.rawValue) running=\(isRunning)")
        }

        // 空闲时停表：未跟读 / 无吸附 / 未自动滚动 → 不再 120Hz 空转耗电（下次需要时 ensureTicking 会重启）
        if !isRunning && snapTarget == nil && !isAutoScrolling {
            stopTicking()
        }
    }

    private var lastTickDate: Date?
    private var lastVerifyLog = Date.distantPast
    private var lastRecognitionLog = Date.distantPast
    private func frameDelta(now: Date) -> TimeInterval {
        defer { lastTickDate = now }
        guard let last = lastTickDate else { return 1.0 / 120.0 }
        let dt = now.timeIntervalSince(last)
        // 上限与 FollowSpring.step 的 dt 钳制（0.1s）同口径：卡顿帧不会慢放动画
        if dt <= 0 || dt > 0.1 { return 1.0 / 120.0 }
        return dt
    }

    /// 物理落位：写镜像 offset + 画布 + 探针标签
    private func presentOffset(_ offset: CGFloat) {
        if scrollOffset != offset { scrollOffset = offset }
        canvas?.setOffset(offset)
        updateProbeLabelIfNeeded()
    }

    /// 布局 / 字号变化后：直接落到当前目标（不做动画）。
    /// 用连续目标：行中位置不跳回行首（游标在行首/为 0 时与离散目标一致）。
    private func pinOffsetToTarget() {
        let tgt = continuousTargetOffset()
        snapTarget = nil
        physics.reset(offset: tgt)
        presentOffset(tgt)
        syncCanvasRenderState(force: true)
        lastTickDate = nil
    }

    /// 重连归位：偏移直接回 0
    private func hardResetOffset() {
        snapTarget = nil
        physics.reset(offset: 0)
        presentOffset(0)
    }

    private func syncCursorFromOffset() {
        guard let br = breakResult, !br.lines.isEmpty else { return }
        let line = ScrollTarget.anchorLine(offset: physics.offset, anchorY: readLineOffset(),
                                           lineHeight: lineHeight, lineCount: br.lines.count)
        let firstToken = br.lines[line].first ?? 0
        if firstToken > engine.cursor {
            engine.takeover(cursor: firstToken, currentCumulative: lastCumulative)
        }
    }

    private func syncStateForUI() {
        let d = engine.diagnostics(now: Date())
        diagnostics = d
        state = d.state
    }

    // MARK: - 语音跟读控制

    func startVoice() {
        // 同步幂等：异步权限流程期间重复调用直接忽略（防多实例/多引擎）
        guard !isEngineActive, !isStartingVoice else { return }
        #if DEBUG
        // UI 测试模式：模拟启动（跳过权限与音频后端，专注验证 UI 机制）
        if VoiceTestHarness.isUITestMode {
            isEngineActive = true
            isRunning = true
            userWantsVoice = true
            ensureTicking()
            return
        }
        #endif
        userWantsVoice = true
        isStartingVoice = true
        sfStartFailureCount = 0 // 用户手动开启：连续启动失败计数重新计
        statusMessage = ""
        startVoiceGeneration += 1
        let generation = startVoiceGeneration
        startVoiceTask = Task { [weak self] in
            guard let self else { return }
            let ok = await self.requestPermissions()
            // 过期任务（等权限期间被 stopVoice 作废 / 已被新一轮启动取代）：不碰任何状态
            guard generation == self.startVoiceGeneration else { return }
            self.isStartingVoice = false
            self.startVoiceTask = nil
            guard !Task.isCancelled else { return }
            // 权限返回后先看用户意图：等待期间用户已关闭（stopVoice 置 userWantsVoice = false）
            // → 直接放弃，不启动后端、不设 isEngineActive
            guard self.userWantsVoice else {
                print("[CueLine] 权限返回时用户已关闭语音，放弃启动后端")
                return
            }
            if !ok {
                self.permissionDenied = true
                self.statusMessage = "麦克风或语音识别权限被拒绝"
                print("[CueLine] 权限被拒，无法启动语音")
                return
            }
            self.permissionDenied = false
            self.startBackend()
        }
    }

    private func requestPermissions() async -> Bool {
        if #available(iOS 17.0, *) {
            let mic = await AVAudioApplication.requestRecordPermission()
            guard mic else { return false }
        } else {
            let mic = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
                AVAudioSession.sharedInstance().requestRecordPermission { c.resume(returning: $0) }
            }
            guard mic else { return false }
        }
        let speech = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            // @Sendable：系统回调跑在后台队列，不能被推断为主线程隔离（否则运行时崩溃）
            SFSpeechRecognizer.requestAuthorization { @Sendable status in
                c.resume(returning: status == .authorized)
            }
        }
        return speech
    }

    private func startBackend() {
        let vocab = biasVocabulary()
        let onCumulative: @MainActor (String) -> Void = { [weak self] text in
            self?.handleCumulative(text)
        }
        let onLevel: @MainActor (Float) -> Void = { [weak self] peak in
            guard let self else { return }
            // 增益 ×4 + 平滑：正常说话时音量条明显跳动
            self.micLevel = max(min(1, peak * 4), self.micLevel * 0.9)
        }
        let onError: @MainActor (String) -> Void = { [weak self] msg in
            print("[CueLine] 引擎错误: \(msg)")
            self?.handleError(msg)
        }
        let onReady: @MainActor () -> Void = { [weak self] in
            guard let self else { return }
            // 成功启动（onReady 到达）：连续启动失败计数归零
            self.sfStartFailureCount = 0
            self.isVoicePreparing = false
            self.isEngineActive = true
            self.isRunning = true
            self.statusMessage = ""
            UIApplication.shared.isIdleTimerDisabled = true
            self.ensureTicking()
            print("[CueLine] 语音链路就绪，跟读已激活")
            self.showToast("语音跟踪已开启")
        }
        // 架构决策：只用 SFSpeechRecognizer 稳定累积转写 + FollowEngine.consume() 窄窗口增量对齐。
        // SpeechAnalyzer 的 volatile 大改写迫使引擎走全文对齐，会导致常见词一口气
        // 把游标弹到稿子中后段并卡死，无法做到「读到哪跟到哪」。SF 路径是 QCam 同款已知稿约束方案。
        print("[CueLine] 启动 SFSpeechRecognizer（稳定累积转写 + 窄窗口增量对齐）")
        isVoicePreparing = true
        isEngineActive = false
        isRunning = false
        statusMessage = "正在准备语音识别…"
        startSFFallback(vocabulary: vocab, onCumulative: onCumulative, onLevel: onLevel, onError: onError, onReady: onReady)
    }

    private func startSFFallback(
        vocabulary: [String],
        onCumulative: @escaping @MainActor (String) -> Void,
        onLevel: @escaping @MainActor (Float) -> Void,
        onError: @escaping @MainActor (String) -> Void,
        onReady: @escaping @MainActor () -> Void
    ) {
        let sf = SFSpeechBackend()
        sf.onReady = onReady
        let started = sf.start(
            locale: Locale(identifier: "zh-CN"), contextualStrings: vocabulary,
            onCumulative: onCumulative, onLevel: onLevel,
            onFinal: { [weak self] in self?.handleFinalRestart() },
            onError: onError
        )
        if started {
            print("[CueLine] SFSpeechRecognizer 兜底引擎已启动")
            // 成功启动：连续启动失败计数归零
            sfStartFailureCount = 0
            backend = sf
            isVoicePreparing = false
            isEngineActive = true
            isRunning = true
            ensureTicking()
            UIApplication.shared.isIdleTimerDisabled = true
            showToast("语音跟踪已开启")
        } else {
            sfStartFailureCount += 1
            print("[CueLine] SFSpeechRecognizer 启动失败（连续第 \(sfStartFailureCount)/\(Self.maxSFStartFailures) 次）")
            if sfStartFailureCount >= Self.maxSFStartFailures {
                // 连续启动失败达到上限：停止自动重试（不再走 handleError → 1.5s 重连的无限循环）。
                // 计数归零 + userWantsVoice = false：用户手动再点语音开关仍可重新尝试。
                sfStartFailureCount = 0
                userWantsVoice = false
                isVoicePreparing = false
                isEngineActive = false
                isRunning = false
                statusMessage = "语音识别无法启动：请检查麦克风权限与系统语音识别是否可用"
                UIApplication.shared.isIdleTimerDisabled = false
                print("[CueLine] 语音识别连续启动失败 \(Self.maxSFStartFailures) 次，停止自动重试，等待用户手动重开")
            } else {
                // 未达上限：按原逻辑走 handleError 自动重连（运行中识别出错也走这条路，不受计数限制）
                handleError("语音识别无法启动（请检查麦克风权限与系统语言支持）")
            }
        }
    }

    func stopVoice() {
        userWantsVoice = false
        // 作废仍在等权限的启动任务：清理 isStartingVoice 并让过期任务直接放弃，
        // 用户关闭后可以立刻重新开启（不会被旧的 isStartingVoice 挡住）
        startVoiceGeneration += 1
        startVoiceTask?.cancel()
        startVoiceTask = nil
        isStartingVoice = false
        sfStartFailureCount = 0
        backend?.stop()
        backend = nil
        isVoicePreparing = false
        isEngineActive = false
        isRunning = false
        state = .waiting
        micLevel = 0
        statusMessage = ""
        physics.stop()
        UIApplication.shared.isIdleTimerDisabled = false
        lastTickDate = nil
    }

    /// 跟读固定常驻：出错或自然结束时自动重连，只有用户手动关闭才真正停止。
    /// 重连只重置识别会话侧状态（累积转写、滚动惯性）；游标与画布位置原地保留，
    /// 重连后的新累积转写从当前游标继续跟读，不再把读到一半的进度拉回开头。
    private func handleError(_ msg: String) {
        guard userWantsVoice else { return }
        print("[CueLine] 识别异常，准备自动重连: \(msg)")
        statusMessage = msg.contains("1110")
            ? "识别引擎短暂未收到声音，正在自动恢复…"
            : "语音识别中断，正在自动恢复…"
        backend?.stop()
        backend = nil
        isEngineActive = false
        isRunning = false
        // 识别会话侧状态重置：新会话的累积转写从空开始；游标/画布 offset 保持不动
        lastCumulative = ""
        physics.stop() // 只清断线前的滚动惯性（不改 offset）
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard let self, self.userWantsVoice, !self.isEngineActive else { return }
            self.startBackend()
        }
    }

    private func handleFinalRestart() {
        guard userWantsVoice else { return }
        backend?.stop()
        backend = nil
        isEngineActive = false
        isRunning = false
        // SF 会话自然结束（时长上限/长静音）后重建识别会话：只重置识别侧状态，
        // 游标与画布位置保留，新的累积转写从当前游标继续对齐。
        lastCumulative = ""
        physics.stop() // 只清滚动惯性（不改 offset）
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard let self, self.userWantsVoice, !self.isEngineActive else { return }
            self.startBackend()
        }
    }

    /// 识别累积串 → 引擎窄窗口增量对齐（禁止全文搜索）
    private func handleCumulative(_ text: String) {
        lastCumulative = text
        // 手动跳转保持期内：跟读不推进，等用户读到跳转位置附近
        if let hold = holdUntil, Date() < hold {
            return
        }
        // 极简 FollowMatcher 对齐（替换复杂 FollowEngine.consume）：行为简单可预测，
        // 插话「原地等待」是隐式的（对不上就不推进）。
        // 统一口径：FollowMatcher.keys 产出 token 级键（中文逐字 / 英文整词 / 数字逐位），
        // 与 scriptKeys（ScriptIndex.tokenKeys）一一对应，返回的 newCursor 就是 token 下标。
        let heard = FollowMatcher.keys(text)
        let newCursor = FollowMatcher.follow(cursor: engine.cursor, script: scriptKeys, heard: heard)
        if newCursor != engine.cursor {
            engine.setCursor(newCursor)
            updateProbeLabelIfNeeded()
        }
        // 节流：每 0.6s 最多一条，避免刷屏
        let now = Date()
        if now.timeIntervalSince(lastRecognitionLog) >= 0.6 {
            lastRecognitionLog = now
            print("[CueLine] 识别增量: \"\(text.suffix(24))\" 游标=\(engine.cursor) 状态=\(engine.state.rawValue)")
        }
    }

    /// 稿件词表偏置：去重后按长度取最能代表稿件的词（专名/术语优先）
    private func biasVocabulary() -> [String] {
        var freq: [String: Int] = [:]
        var display: [String: String] = [:]
        for t in scriptIndex.tokens {
            freq[t.key, default: 0] += 1
            if display[t.key] == nil { display[t.key] = t.raw }
        }
        let rare = freq.filter { $0.value <= 2 }.map { $0.key }
        let ranked = rare.sorted { (display[$0] ?? "").count > (display[$1] ?? "").count }
        return ranked.prefix(60).compactMap { display[$0] }
    }

    // MARK: - 画布接入 / 手动滚动（UIScrollView 原生手势）

    /// SwiftUI 画布创建时注入（回调：开始拖 / 滚动停稳 / 偏移变化）
    func attachCanvas(_ view: PrompterCanvasView) {
        canvas = view
        view.onUserInteractionBegan = { [weak self] in self?.userScrollBegan() }
        view.onUserScrollSettled = { [weak self] offset in self?.userScrollSettled(offset: offset) }
        view.onOffsetChanged = { [weak self] offset in self?.canvasOffsetChanged(offset) }
        syncCanvasRenderState(force: true)
        view.setOffset(physics.offset)
        updateProbeLabelIfNeeded()
    }

    /// 视图重建后（普通界面 ↔ 提词台模式切换）确保 VM 推送给当前画布
    func ensureCanvasAttached(_ view: PrompterCanvasView) {
        if canvas !== view { attachCanvas(view) }
    }

    /// 手指按在画布上时的滚动起点（判断这次拖动是否真的滚动了）
    private var scrollBeganOffset: CGFloat = 0

    /// 手指开始拖动画布：弹簧让位，取消未完成的吸附
    func userScrollBegan() {
        snapTarget = nil
        scrollBeganOffset = canvas?.contentOffset.y ?? physics.offset
        lastTickDate = nil
    }

    /// 画布偏移变化（用户拖动 / 惯性滑行 / 物理落位都会走到）
    func canvasOffsetChanged(_ offset: CGFloat) {
        if scrollOffset != offset { scrollOffset = offset }
        updateProbeLabelIfNeeded()
    }

    /// 手动滚动停稳（松手无惯性，或惯性滑行结束）：
    /// 游标接管到锚点所在行，再平滑吸附到该行锚点（不再瞬移）。
    /// 只有「真的滚动了」才接管游标：
    /// - 短稿没得滚（maxOffset=0）或还在回弹越界时，不挪游标；
    /// - 净位移不足 2pt（只是点了一下/抖了一下）视为没滚。
    func userScrollSettled(offset: CGFloat) {
        let maxOff = maxOffset()
        guard maxOff > 0.5, offset >= -0.5, offset <= maxOff + 0.5 else {
            snapTarget = nil
            physics.reset(offset: ScrollTarget.clamp(offset, maxOffset: maxOff))
            return
        }
        let settled = ScrollTarget.clamp(offset, maxOffset: maxOff)
        guard abs(settled - scrollBeganOffset) >= 2 else {
            snapTarget = nil
            physics.reset(offset: settled)
            return
        }
        physics.reset(offset: settled)
        snapTarget = nil
        guard let br = breakResult, !br.lines.isEmpty else { return }
        let line = ScrollTarget.anchorLine(offset: settled, anchorY: readLineOffset(),
                                           lineHeight: lineHeight, lineCount: br.lines.count)
        let token = br.lines[line].first ?? 0
        engine.takeover(cursor: token, currentCumulative: lastCumulative)
        if isRunning { state = .following }
        // 游标已落在第 line 行行首 → cursorLineIndex 就是 line → targetOffset = anchorOffset(line)，
        // 与用户停的位置一致（不再少一行）
        snapTarget = targetOffset()
        ensureTicking()
        lastTickDate = nil
        syncCanvasRenderState()
        updateProbeLabelIfNeeded()
    }

    // MARK: - 画布渲染状态

    private func syncCanvasRenderState(force: Bool = false) {
        guard let canvas else { return }
        let cursorLine = cursorLineIndex()
        // 跟读 / 自动滚动中隐藏米金高亮条（Phase 1 行为）；空闲时压在当前行
        let activelyFollowing = isRunning || isAutoScrolling
        let showBar = !activelyFollowing || engine.cursor == 0
        // 已读分界 = 当前阅读行：行号 < readBoundary 的行整行置灰
        var readBoundary = 0
        if isRunning, engine.cursor > 0 {
            readBoundary = cursorLineIndex()
        }
        let sig = CanvasSignature(layoutRev: layoutRevision, cursorLine: cursorLine,
                                  showBar: showBar, readBoundary: readBoundary, running: isRunning)
        guard force || sig != lastCanvasSignature else { return }
        lastCanvasSignature = sig
        let font = UIFont.systemFont(ofSize: effectiveFontSize, weight: .semibold)
        guard let br = breakResult, !br.lines.isEmpty else {
            canvas.apply(PrompterCanvasView.RenderState(
                lineTexts: [], font: font,
                lineHeight: lineHeight, cursorLine: 0, showBar: false, readBoundary: 0,
                textInsetX: textInsetX, textAlign: textAlign))
            return
        }
        canvas.apply(PrompterCanvasView.RenderState(
            lineTexts: br.lineTexts,
            font: font,
            lineHeight: lineHeight,
            cursorLine: cursorLine,
            showBar: showBar,
            readBoundary: readBoundary,
            textInsetX: textInsetX,
            textAlign: textAlign))
    }

    private var lastProbeLabelAt = Date.distantPast
    private var probeUpdatePending = false

    /// DEBUG 探针标签（UI 测试读 offset/cursor/run/mode）。
    /// 限频 0.2s：弹簧动画期间 offset 每帧都在变，每帧改 accessibilityLabel
    /// 会触发无障碍树反复更新（拖慢真机 Debug 帧率，也是 XCUITest 快照滞后的来源之一）。
    private func updateProbeLabelIfNeeded(force: Bool = false) {
        #if DEBUG
        guard let canvas else { return }
        let label = "offset-\(Int(scrollOffset)) cursor-\(engine.cursor) run-\(isRunning) mode-\(mode.rawValue)"
        if label == lastProbeLabel {
            probeUpdatePending = false
            return
        }
        let now = Date()
        if !force, now.timeIntervalSince(lastProbeLabelAt) < 0.2 {
            probeUpdatePending = true
            return
        }
        lastProbeLabel = label
        lastProbeLabelAt = now
        probeUpdatePending = false
        canvas.accessibilityLabel = label
        #endif
    }

    func jumpToParagraph(_ index: Int) {
        let paragraphs = scriptIndex.paragraphs
        guard index >= 0, index < paragraphs.count else { return }
        let startToken = paragraphs[index].lowerBound
        engine.takeover(cursor: startToken, currentCumulative: lastCumulative)
        snap(to: targetOffset())
    }

    func jumpLine(_ delta: Int) {
        guard let br = breakResult, !br.lines.isEmpty else { return }
        let line = engine.cursor > 0
            ? br.lineOfToken[max(0, min(engine.cursor - 1, scriptIndex.tokens.count - 1))]
            : 0
        let newLine = max(0, min(line + delta, br.lines.count - 1))
        let token = br.lines[newLine].first ?? 0
        engine.takeover(cursor: token, currentCumulative: lastCumulative)
        snap(to: targetOffset())
    }

    /// 平滑滚到目标（临界阻尼弹簧由 tick 驱动，不再瞬移）
    private func snap(to target: CGFloat) {
        let clamped = ScrollTarget.clamp(target, maxOffset: maxOffset())
        if isAutoScrolling {
            // 自动滚动中跳转：直接落位，随后从新位置继续匀速滚
            physics.reset(offset: clamped)
            presentOffset(clamped)
            syncCursorFromOffset()
            return
        }
        snapTarget = clamped
        ensureTicking()
        lastTickDate = nil
        syncCanvasRenderState()
        updateProbeLabelIfNeeded()
    }

    // MARK: - 播放键（匀速自动滚动，独立于语音跟读开关）

    /// 播放 / 暂停：播放 = 按滚动速度匀速自动下滚；暂停 = 停在当前位置
    func toggleAutoScroll() {
        if isAutoScrolling {
            stopAutoScroll()
        } else {
            startAutoScroll()
        }
    }

    private func startAutoScroll() {
        guard maxOffset() > 0.5 else {
            showToast("稿件不足一屏，无需滚动")
            return
        }
        // 已在末尾：从头开始播放
        if physics.offset >= maxOffset() - 0.5 {
            engine.takeover(cursor: 0, currentCumulative: lastCumulative)
            physics.reset(offset: 0)
            presentOffset(0)
        }
        isAutoScrolling = true
        mode = .fixed
        snapTarget = nil
        ensureTicking()
        lastTickDate = nil
        physics.reset(offset: physics.offset)
        syncCanvasRenderState()
        updateProbeLabelIfNeeded()
    }

    private func stopAutoScroll() {
        guard isAutoScrolling else { return }
        isAutoScrolling = false
        mode = .voice
        physics.stop()
        lastTickDate = nil
        syncCanvasRenderState()
        updateProbeLabelIfNeeded()
    }

    /// 一键置顶：游标与滚动归零，保持跟读常驻
    func jumpToTop() {
        // 传当前累积转写（而非空串）：否则下一句语音会把全部历史内容重灌成新增量，游标乱跳
        engine.takeover(cursor: 0, currentCumulative: lastCumulative)
        snap(to: 0)
        holdUntil = Date().addingTimeInterval(Self.jumpHoldInterval) // 跳转保持期：8 秒内跟读不拉回
        showToast("已回到开头")
    }

    /// 一键到尾：游标与滚动置到末尾，保持跟读常驻
    func jumpToEnd() {
        guard let br = breakResult, !br.lines.isEmpty else { return }
        let lastToken = max(0, scriptIndex.tokens.count - 1)
        // 传当前累积转写（与 jumpToTop 一致）：否则下一句语音会把全部历史重灌成新增量，游标乱跳
        engine.takeover(cursor: lastToken, currentCumulative: lastCumulative)
        snap(to: maxOffset())
        holdUntil = Date().addingTimeInterval(Self.jumpHoldInterval) // 跳转保持期：8 秒内跟读不拉回
        showToast("已跳到末尾（共 \(br.lines.count) 行）")
    }

    func reset() {
        jumpToTop()
    }

    /// 稿件更新后重建索引
    func reloadScript() {
        let index = ScriptIndex(rawText: script.content)
        scriptIndex = index
        engine = FollowEngine(script: script.content, params: engine.params)
        // 与 init 同口径：稿件键取 token 级，随稿件重建
        scriptKeys = index.tokenKeys
        breakResult = nil
        reset()
        if viewportSize != .zero {
            updateLayout(size: viewportSize, safeTop: safeAreaTop)
        }
    }
}
