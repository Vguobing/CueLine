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
    private(set) var scroller = ScrollController()
    private var backend: SpeechBackend?
    private var lastCumulative = ""
    /// 响应式滚动偏移：ScrollController 非 @Observable，其 offset 变化不触发重绘，
    /// 这里桥接一份可观察的镜像，视图绑定它（替代 TimelineView 每帧轮询重建）。
    var scrollOffset: CGFloat = 0
    /// 滚动驱动定时器：替代 TimelineView(.periodic)（其每 16ms 重建 content 会打断拖动手势）
    private var tickTimer: Timer?
    /// 稿子拼音键数组（FollowMatcher 对齐用，init/reload 时算一次）
    private var scriptKeys: [String] = []
    /// 手动跳转后的保持期：期间跟读不推进（防止「回到开头」被声源立即拉回）
    private var holdUntil: Date?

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
    var readLineFraction: CGFloat = 0.40   // READ 线在视口的位置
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
        self.script = script
        self.scriptIndex = ScriptIndex(rawText: script.content)
        self.engine = FollowEngine(script: script.content, params: TuningParams.preset(named: preset))
        self.scriptKeys = FollowMatcher.keys(script.content)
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
        scroller.seek(to: targetOffset(), maxOffset: maxOffset())
        syncScrollOffset()
        lastTickDate = nil
    }

    /// 字号即时调整（工具胶囊 +/- 按钮）
    func setFontSize(_ size: CGFloat) {
        fontSize = max(18, min(44, size))
        rebuildBreakResult()
        scroller.seek(to: targetOffset(), maxOffset: maxOffset())
        syncScrollOffset()
        lastTickDate = nil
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
        scroller.seek(to: targetOffset(), maxOffset: maxOffset())
        syncScrollOffset()
        lastTickDate = nil
    }

    private func rebuildBreakResult() {
        let font = UIFont.systemFont(ofSize: fontSize)
        breakResult = LineBreaker.breakLines(script: scriptIndex, font: font,
                                             maxWidth: max(1, panelSize.width - 32))
    }

    func changePreset(_ preset: String) {
        engine.params = TuningParams.preset(named: preset)
    }

    func maxOffset() -> CGFloat {
        // 标准滚动：文字总高减可见高，能滚到「最后一行在框底」（看到结尾）
        guard let br = breakResult, !br.lines.isEmpty else { return 0 }
        let visibleHeight = panelSize.height - 16 - 8
        return max(0, CGFloat(br.lines.count) * lineHeight - visibleHeight)
    }

    /// 当前阅读行在浮窗内的锚点位置（框中间偏上，眼神不上下扫；全 App 唯一口径）
    func readLineOffset() -> CGFloat { panelSize.height * 0.4 }

    /// 游标 → 滚动目标：让当前阅读行顶部停在 readLineOffset 锚点（开头时 clamp 0，第一行贴顶）
    func targetOffset() -> CGFloat {
        guard let br = breakResult, !br.lines.isEmpty else { return 0 }
        let tokenIdx = max(0, min(engine.cursor - 1, scriptIndex.tokens.count - 1))
        let line = engine.cursor > 0 ? br.lineOfToken[tokenIdx] : 0
        return max(0, CGFloat(line) * lineHeight - readLineOffset())
    }

    // MARK: - 每帧驱动（Timer 调用，替代 TimelineView）

    /// 启动滚动驱动定时器（60fps）。替代 TimelineView(.periodic)：
    /// TimelineView 每 16ms 重建 content 会打断拖动手势（滑动失灵的根因）。
    func startTicking() {
        guard tickTimer == nil else { return }
        // 30fps 足够平滑；Timer 在 RunLoop.main，闭包即主线程，直接同步 tick，
        // 不再每帧创建 Task（Task 累积会拖垮主线程导致卡死）
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.tick(now: Date())
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        tickTimer = timer
    }

    func stopTicking() {
        tickTimer?.invalidate()
        tickTimer = nil
    }

    /// 把 ScrollController 的 offset 桥接为可观察的 scrollOffset（驱动视图重绘）
    private func syncScrollOffset() {
        if scrollOffset != scroller.offset {
            scrollOffset = scroller.offset
        }
    }

    func tick(now: Date) {
        guard breakResult != nil, viewportSize != .zero else { return }
        // 用户手指拖动期间不得被自动滚动拉回（否则手一滑就弹回，看起来「滑不动」）
        guard !scroller.isHeldByUser else { return }
        let target = targetOffset()
        let maxOff = maxOffset()

        switch mode {
        case .voice where isRunning:
            let dt = scrollerTickDelta(now: now)
            scroller.voiceTrackingTick(target: target, dt: dt, maxOffset: maxOff,
                                       featherFraction: featherFraction,
                                       maxVelocity: 260, minVelocity: 40)
        case .fixed where isRunning:
            let delta = scroller.advance(now: now, speed: Double(autoSpeed))
            scroller.apply(delta: delta, maxOffset: maxOff)
            // 固定速度也推进游标（共用同一游标）
            syncCursorFromOffset()
        default:
            break
        }
        syncStateForUI()
        syncScrollOffset()

        // 端到端验证日志：每秒一帧「游标 + 滚动偏移」，断言两者都在推进
        if now.timeIntervalSince(lastVerifyLog) >= 1 {
            lastVerifyLog = now
            print("[CueLine-VERIFY] cursor=\(engine.cursor)/\(scriptIndex.tokens.count) offset=\(Int(scroller.offset)) maxOff=\(Int(maxOffset())) lines=\(breakResult?.lines.count ?? -1) target=\(Int(targetOffset())) readLine=\(Int(readLineOffset())) panelH=\(Int(panelSize.height)) lh=\(Int(lineHeight)) state=\(state.rawValue) running=\(isRunning)")
        }
    }

    private var lastTickDate: Date?
    private var lastVerifyLog = Date.distantPast
    private var lastRecognitionLog = Date.distantPast
    private func scrollerTickDelta(now: Date) -> TimeInterval {
        let dt: TimeInterval
        if let last = lastTickDate {
            dt = min(max(now.timeIntervalSince(last), 0.001), 0.1)
        } else {
            dt = 1.0 / 60.0
        }
        lastTickDate = now
        return dt
    }

    private func syncCursorFromOffset() {
        guard let br = breakResult, !br.lines.isEmpty else { return }
        // 锚点行 = 滚动偏移 + 锚点位置 对应的行号
        let line = Int((scroller.offset + readLineOffset()) / lineHeight)
        let clampedLine = max(0, min(line, br.lines.count - 1))
        let firstToken = br.lines[clampedLine].first ?? 0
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
        scroller.resetVoiceVelocity()
        UIApplication.shared.isIdleTimerDisabled = false
        lastTickDate = nil
    }

    /// 跟读固定常驻：出错或自然结束时自动重连，只有用户手动关闭才真正停止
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
        engine.reset()
        scroller.reset()
        lastCumulative = ""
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
        // SF 会话重建从头转写，引擎与游标必须同步归零，否则旧游标卡住无法重锚定
        engine.reset()
        scroller.reset()
        lastCumulative = ""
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
        // 插话「原地等待」是隐式的（对不上就不推进）
        let heard = FollowMatcher.keys(text)
        let newCursor = FollowMatcher.follow(cursor: engine.cursor, script: scriptKeys, heard: heard)
        if newCursor != engine.cursor {
            engine.setCursor(newCursor)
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

    // MARK: - 手动接管 / 跳转

    private var dragBaseOffset: CGFloat = 0
    private var dragMagnitude: CGFloat = 0
    private var isDragging = false

    /// DragGesture.onChanged 首次触发时记录基准
    func dragStartedIfNeeded() {
        guard !isDragging else { return }
        isDragging = true
        dragStarted()
    }

    func dragFinishedIfNeeded() {
        guard isDragging else { return }
        isDragging = false
        dragEnded()
    }

    func dragStarted() {
        dragBaseOffset = scroller.offset
        dragMagnitude = 0
    }

    func dragChanged(_ translation: CGSize) {
        dragMagnitude = max(dragMagnitude, abs(translation.height))
        scroller.beginUserHold()
        scroller.seek(to: dragBaseOffset - translation.height, maxOffset: maxOffset())
        syncScrollOffset()
    }

    func dragEnded() {
        scroller.endUserHold()
        lastTickDate = nil
        guard let br = breakResult, !br.lines.isEmpty else { return }
        // 松手后语音追踪从滑动位置续接（DragGesture.minimumDistance 已过滤轻点，不再设 24pt 阈值——否则轻滑会被跟读拉回「倒回」）
        let line = max(0, min(Int((scroller.offset + readLineOffset()) / lineHeight), br.lines.count - 1))
        let token = br.lines[line].first ?? 0
        engine.takeover(cursor: token, currentCumulative: lastCumulative)
        // 精确对齐：把 offset 钉到 cursor 的目标位置，避免松手后 tick 再拉一下（倒回/前跳半行的元凶）
        scroller.seek(to: targetOffset(), maxOffset: maxOffset())
        syncScrollOffset()
        state = .following
    }

    func jumpToParagraph(_ index: Int) {
        let paragraphs = scriptIndex.paragraphs
        guard index >= 0, index < paragraphs.count else { return }
        let startToken = paragraphs[index].lowerBound
        engine.takeover(cursor: startToken, currentCumulative: lastCumulative)
        scroller.seek(to: targetOffset(), maxOffset: maxOffset())
        syncScrollOffset()
        lastTickDate = nil
    }

    func jumpLine(_ delta: Int) {
        guard let br = breakResult, !br.lines.isEmpty else { return }
        let line = engine.cursor > 0
            ? br.lineOfToken[max(0, min(engine.cursor - 1, scriptIndex.tokens.count - 1))]
            : 0
        let newLine = max(0, min(line + delta, br.lines.count - 1))
        let token = br.lines[newLine].first ?? 0
        engine.takeover(cursor: token, currentCumulative: lastCumulative)
        scroller.seek(to: targetOffset(), maxOffset: maxOffset())
        syncScrollOffset()
        lastTickDate = nil
    }

    /// 一键置顶：游标与滚动归零，保持跟读常驻
    func jumpToTop() {
        // 传当前累积转写（而非空串）：否则下一句语音会把全部历史内容重灌成新增量，游标乱跳
        engine.takeover(cursor: 0, currentCumulative: lastCumulative)
        scroller.seek(to: 0, maxOffset: maxOffset())
        syncScrollOffset()
        holdUntil = Date().addingTimeInterval(3) // 跳转保持期：3 秒内跟读不拉回
        lastTickDate = nil
        showToast("已回到开头")
    }

    /// 一键到尾：游标与滚动置到末尾，保持跟读常驻
    func jumpToEnd() {
        guard let br = breakResult, !br.lines.isEmpty else { return }
        let lastToken = max(0, scriptIndex.tokens.count - 1)
        // 传当前累积转写（与 jumpToTop 一致）：否则下一句语音会把全部历史重灌成新增量，游标乱跳
        engine.takeover(cursor: lastToken, currentCumulative: lastCumulative)
        scroller.seek(to: maxOffset(), maxOffset: maxOffset())
        syncScrollOffset()
        holdUntil = Date().addingTimeInterval(3) // 跳转保持期：3 秒内跟读不拉回
        lastTickDate = nil
        showToast("已跳到末尾（共 \(br.lines.count) 行）")
    }

    func reset() {
        jumpToTop()
    }

    /// 稿件更新后重建索引
    func reloadScript() {
        scriptIndex = ScriptIndex(rawText: script.content)
        engine = FollowEngine(script: script.content, params: engine.params)
        scriptKeys = FollowMatcher.keys(script.content)
        breakResult = nil
        reset()
        if viewportSize != .zero {
            updateLayout(size: viewportSize)
        }
    }
}
