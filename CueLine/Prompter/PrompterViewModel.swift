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
    var state: FollowState = .waiting
    var showDiagnostics = false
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
    var lineOfCursor: Int {
        guard let br = breakResult, !br.lines.isEmpty, scriptIndex.tokens.count > 0 else { return 0 }
        let tokenIdx = max(0, min(engine.cursor - 1, scriptIndex.tokens.count - 1))
        return engine.cursor > 0 ? br.lineOfToken[tokenIdx] : 0
    }

    // MARK: 布局参数（设置页可调）
    var fontSize: CGFloat = 30
    var readLineFraction: CGFloat = 0.56   // 锚点行在画布高度的位置（QCam 实测 ≈56%）
    var featherFraction: CGFloat = 0.13    // FEATHER 区高度比例
    var autoSpeed: CGFloat = 60            // 固定速度模式 pt/s
    var mirrorH = false
    var mirrorV = false

    // MARK: 布局缓存
    private(set) var breakResult: LineBreaker.Result?
    private(set) var viewportSize: CGSize = .zero
    var lineHeight: CGFloat { fontSize * 1.75 } // 行距加宽（对标 QCam 宽松排版）

    // MARK: 浮窗（QCam 式）
    var panelSize: CGSize = CGSize(width: 340, height: 280)
    /// 浮窗二维定位（原生 padding：上 + 左，拖把手调节，无障碍框=视觉框）
    var panelTopPadding: CGFloat = 24
    var panelLeadingPadding: CGFloat = 24
    var panelDragBase: CGSize?
    var panelPlaced = false

    private(set) var diagnostics: DiagnosticsSnapshot?

    init(script: ScriptItem, preset: String) {
        let index = ScriptIndex(rawText: script.content)
        self.script = script
        self.scriptIndex = index
        self.engine = FollowEngine(script: script.content, params: TuningParams.preset(named: preset))
        // 稿件键必须与 engine.cursor 同一口径（token 下标域）：直接取 ScriptIndex.tokenKeys
        self.scriptKeys = index.tokenKeys
    }

    // MARK: - 布局

    func updateLayout(size: CGSize) {
        // 布局抖动取证：记录任何实质性尺寸变化
        if viewportSize != .zero,
           abs(size.width - viewportSize.width) > 0.5 || abs(size.height - viewportSize.height) > 0.5 {
            print("[CueLine] 布局尺寸变化: \(viewportSize) → \(size)")
        }
        viewportSize = size
        // QCam 规格：浮窗屏幕上部居中、近全宽（只上下移动，无需左右，放宽）、高约 40%
        panelSize = CGSize(width: min(size.width * 0.98, 560), height: min(size.height * 0.40, 380))
        if !panelPlaced {
            panelTopPadding = 0 // 靠顶部（紧贴状态条下方、灵动岛正下方）
            panelLeadingPadding = max(0, (size.width - panelSize.width) / 2)
            panelPlaced = true
        }
        rebuildBreakResult()
        pinOffsetToTarget()
    }

    /// 字号即时调整（工具胶囊 +/- 按钮）
    func setFontSize(_ size: CGFloat) {
        fontSize = max(18, min(44, size))
        rebuildBreakResult()
        pinOffsetToTarget()
    }

    /// 拖把手移动浮窗（只上下移动，左右固定居中）
    func movePanel(by translation: CGSize) {
        if panelDragBase == nil {
            panelDragBase = CGSize(width: panelLeadingPadding, height: panelTopPadding)
        }
        guard let base = panelDragBase else { return }
        let maxY = max(0, viewportSize.height - panelSize.height - 40)
        // 只上下移动；左右固定居中（panelLeadingPadding 不变）
        panelTopPadding = max(0, min(maxY, base.height + translation.height))
    }

    func applyFontSize() {
        guard viewportSize != .zero else { return }
        rebuildBreakResult()
        pinOffsetToTarget()
    }

    private func rebuildBreakResult() {
        let font = UIFont.systemFont(ofSize: fontSize)
        breakResult = LineBreaker.breakLines(script: scriptIndex, font: font,
                                             maxWidth: max(1, panelSize.width - 32))
        layoutRevision += 1
    }

    func changePreset(_ preset: String) {
        engine.params = TuningParams.preset(named: preset)
    }

    /// 画布可见高度（面板高 − 把手 16 − 底部薄边 8）
    var canvasHeight: CGFloat { panelSize.height - 16 - 8 }

    func maxOffset() -> CGFloat {
        // 标准滚动：文字总高减可见高，能滚到「最后一行在框底」（看到结尾）
        guard let br = breakResult, !br.lines.isEmpty else { return 0 }
        return max(0, CGFloat(br.lines.count) * lineHeight - canvasHeight)
    }

    /// 当前阅读行在画布内的锚点位置（QCam 实测 ≈ 画布高 56%；全 App 唯一口径）
    func readLineOffset() -> CGFloat { canvasHeight * readLineFraction }

    /// 游标所在行（连续目标 / 离散目标共用）
    private func cursorLineIndex() -> Int {
        guard let br = breakResult, !br.lines.isEmpty, !scriptIndex.tokens.isEmpty, engine.cursor > 0 else { return 0 }
        let tokenIdx = max(0, min(engine.cursor - 1, scriptIndex.tokens.count - 1))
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

    /// 启动帧驱动（CADisplayLink，ProMotion 上跑 120Hz）。
    /// 每帧只做：同步渲染签名（变了才推）→ 物理迭代 → 写画布 offset。
    /// SwiftUI 视图不再每帧重算（画布是 UIKit）。
    func startTicking() {
        guard displayLink == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(handleFrame(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        displayLink = link
        lastTickDate = nil
    }

    func stopTicking() {
        displayLink?.invalidate()
        displayLink = nil
    }

    @objc private nonisolated func handleFrame(_ link: CADisplayLink) {
        MainActor.assumeIsolated {
            self.tick(now: Date())
        }
    }

    func tick(now: Date) {
        guard breakResult != nil, viewportSize != .zero else { return }
        syncCanvasRenderState()

        let interacting = canvas?.isUserInteracting ?? false
        if !interacting {
            let maxOff = maxOffset()
            switch mode {
            case .voice where isRunning || snapTarget != nil:
                let target = snapTarget ?? continuousTargetOffset()
                let dt = frameDelta(now: now)
                physics.step(to: target, dt: dt, maxOffset: maxOff)
                presentOffset(physics.offset)
                if snapTarget != nil, physics.isSettled(at: target) {
                    snapTarget = nil
                }
            case .fixed where isRunning:
                let dt = frameDelta(now: now)
                let next = ScrollTarget.clamp(physics.offset + autoSpeed * CGFloat(dt), maxOffset: maxOff)
                physics.reset(offset: next)
                presentOffset(next)
                // 固定速度也推进游标（共用同一游标）
                syncCursorFromOffset()
            default:
                break
            }
        }

        // 诊断快照与状态 1Hz 更新（不再每帧加锁复制事件，减负）
        if now.timeIntervalSince(lastVerifyLog) >= 1 {
            lastVerifyLog = now
            syncStateForUI()
            print("[CueLine-VERIFY] cursor=\(engine.cursor)/\(scriptIndex.tokens.count) offset=\(Int(scrollOffset)) maxOff=\(Int(maxOffset())) lines=\(breakResult?.lines.count ?? -1) target=\(Int(snapTarget ?? continuousTargetOffset())) readLine=\(Int(readLineOffset())) panelH=\(Int(panelSize.height)) lh=\(Int(lineHeight)) state=\(state.rawValue) running=\(isRunning)")
        }
    }

    private var lastTickDate: Date?
    private var lastVerifyLog = Date.distantPast
    private var lastRecognitionLog = Date.distantPast
    private func frameDelta(now: Date) -> TimeInterval {
        defer { lastTickDate = now }
        guard let last = lastTickDate else { return 1.0 / 120.0 }
        let dt = now.timeIntervalSince(last)
        if dt <= 0 || dt > 0.25 { return 1.0 / 120.0 }
        return dt
    }

    /// 物理落位：写镜像 offset + 画布 + 探针标签
    private func presentOffset(_ offset: CGFloat) {
        if scrollOffset != offset { scrollOffset = offset }
        canvas?.setOffset(offset)
        updateProbeLabelIfNeeded()
    }

    /// 布局 / 字号变化后：直接落到当前目标（不做动画）
    private func pinOffsetToTarget() {
        let tgt = targetOffset()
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
            return
        }
        #endif
        userWantsVoice = true
        isStartingVoice = true
        statusMessage = ""
        Task {
            defer { isStartingVoice = false }
            let ok = await requestPermissions()
            guard !Task.isCancelled else { return }
            if !ok {
                permissionDenied = true
                statusMessage = "麦克风或语音识别权限被拒绝"
                print("[CueLine] 权限被拒，无法启动语音")
                return
            }
            permissionDenied = false
            startBackend()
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
            self.isVoicePreparing = false
            self.isEngineActive = true
            self.isRunning = true
            self.statusMessage = ""
            UIApplication.shared.isIdleTimerDisabled = true
            print("[CueLine] 语音链路就绪，跟读已激活")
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
            onModelNeeded: {}, onModelProgress: { _ in },
            onFinal: { [weak self] in self?.handleFinalRestart() },
            onUnavailable: {}, onError: onError
        )
        if started {
            print("[CueLine] SFSpeechRecognizer 兜底引擎已启动")
            backend = sf
            isVoicePreparing = false
            isEngineActive = true
            isRunning = true
            UIApplication.shared.isIdleTimerDisabled = true
        } else {
            print("[CueLine] SFSpeechRecognizer 启动失败")
            handleError("语音识别无法启动（请检查麦克风权限与系统语言支持）")
        }
    }

    func stopVoice() {
        userWantsVoice = false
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

    /// 手指开始拖动画布：弹簧让位，取消未完成的吸附
    func userScrollBegan() {
        snapTarget = nil
        lastTickDate = nil
    }

    /// 画布偏移变化（用户拖动 / 惯性滑行 / 物理落位都会走到）
    func canvasOffsetChanged(_ offset: CGFloat) {
        if scrollOffset != offset { scrollOffset = offset }
        updateProbeLabelIfNeeded()
    }

    /// 手动滚动停稳（松手无惯性，或惯性滑行结束）：
    /// 游标接管到锚点所在行，再平滑吸附到该行锚点（不再瞬移）。
    func userScrollSettled(offset: CGFloat) {
        physics.reset(offset: offset)
        snapTarget = nil
        guard let br = breakResult, !br.lines.isEmpty else { return }
        let line = ScrollTarget.anchorLine(offset: offset, anchorY: readLineOffset(),
                                           lineHeight: lineHeight, lineCount: br.lines.count)
        let token = br.lines[line].first ?? 0
        engine.takeover(cursor: token, currentCumulative: lastCumulative)
        state = .following
        snapTarget = targetOffset()
        lastTickDate = nil
        syncCanvasRenderState()
        updateProbeLabelIfNeeded()
    }

    // MARK: - 画布渲染状态

    private func syncCanvasRenderState(force: Bool = false) {
        guard let canvas else { return }
        let cursorLine = cursorLineIndex()
        let showBar = !isRunning || engine.cursor == 0
        var readBoundary = 0
        if isRunning, engine.cursor > 0, let br = breakResult, !scriptIndex.tokens.isEmpty {
            let idx = max(0, min(engine.cursor - 1, scriptIndex.tokens.count - 1))
            readBoundary = br.lineOfToken[idx]
        }
        let sig = CanvasSignature(layoutRev: layoutRevision, cursorLine: cursorLine,
                                  showBar: showBar, readBoundary: readBoundary, running: isRunning)
        guard force || sig != lastCanvasSignature else { return }
        lastCanvasSignature = sig
        guard let br = breakResult, !br.lines.isEmpty else {
            canvas.apply(PrompterCanvasView.RenderState(
                lineTexts: [], font: UIFont.systemFont(ofSize: fontSize, weight: .semibold),
                lineHeight: lineHeight, cursorLine: 0, showBar: false, readBoundary: 0))
            return
        }
        canvas.apply(PrompterCanvasView.RenderState(
            lineTexts: br.lineTexts,
            font: UIFont.systemFont(ofSize: fontSize, weight: .semibold),
            lineHeight: lineHeight,
            cursorLine: cursorLine,
            showBar: showBar,
            readBoundary: readBoundary))
    }

    private func updateProbeLabelIfNeeded() {
        #if DEBUG
        guard let canvas else { return }
        let label = "offset-\(Int(scrollOffset)) cursor-\(engine.cursor) run-\(isRunning) mode-\(mode.rawValue)"
        if label != lastProbeLabel {
            lastProbeLabel = label
            canvas.accessibilityLabel = label
        }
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
        snapTarget = ScrollTarget.clamp(target, maxOffset: maxOffset())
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
            updateLayout(size: viewportSize)
        }
    }
}
