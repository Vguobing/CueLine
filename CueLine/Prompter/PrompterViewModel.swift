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
    /// 新引擎（SpeechAnalyzer）走「全量重对齐」；旧引擎走增量 delta
    private var analyzerMode = false

    // MARK: UI 状态
    var mode: Mode = .voice
    var isRunning = false
    var state: FollowState = .waiting
    var showDiagnostics = false
    var statusMessage = ""
    var isEngineActive = false // 语音后端是否已启动
    var isVoicePreparing = false // 语音链路准备中（模型下载 / tap 安装）
    var micLevel: Float = 0    // 麦克风音量（0~1，可视化「声音有没有进来」）
    var permissionDenied = false // 权限被拒时显示「去设置」按钮
    var toast: String = ""     // 短提示（如「语音跟踪已开启」，1.6 秒自动消失）
    private var toastTask: Task<Void, Never>?
    private var isStartingVoice = false // 异步启动中去重

    func showToast(_ text: String) {
        toast = text
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(for: .seconds(1.6))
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
    var lineHeight: CGFloat { fontSize * 1.5 }

    // MARK: 浮窗（QCam 式）
    var panelSize: CGSize = CGSize(width: 340, height: 280)
    var panelCenter: CGPoint = CGPoint(x: 200, y: 300)
    var panelDragBase: CGPoint?
    var panelPlaced = false

    private(set) var diagnostics: DiagnosticsSnapshot?

    init(script: ScriptItem, preset: String) {
        self.script = script
        self.scriptIndex = ScriptIndex(rawText: script.content)
        self.engine = FollowEngine(script: script.content, params: TuningParams.preset(named: preset))
    }

    // MARK: - 布局

    func updateLayout(size: CGSize) {
        // 布局抖动取证：记录任何实质性尺寸变化
        if viewportSize != .zero,
           abs(size.width - viewportSize.width) > 0.5 || abs(size.height - viewportSize.height) > 0.5 {
            print("[CueLine] 布局尺寸变化: \(viewportSize) → \(size)")
        }
        viewportSize = size
        // QCam 规格：浮窗约占屏宽 86%、屏高 42%
        panelSize = CGSize(width: min(size.width * 0.86, 480), height: min(size.height * 0.42, 380))
        if !panelPlaced {
            panelCenter = CGPoint(x: size.width / 2, y: size.height * 0.30)
            panelPlaced = true
        }
        rebuildBreakResult()
        scroller.seek(to: targetOffset(), maxOffset: maxOffset())
        lastTickDate = nil
    }

    /// 字号即时调整（工具胶囊 +/- 按钮）
    func setFontSize(_ size: CGFloat) {
        fontSize = max(18, min(44, size))
        rebuildBreakResult()
        scroller.seek(to: targetOffset(), maxOffset: maxOffset())
        lastTickDate = nil
    }

    /// 拖把手移动浮窗（浮窗组 = 录制簇 + 提词框 + 工具胶囊）
    func movePanel(by translation: CGSize) {
        if panelDragBase == nil { panelDragBase = panelCenter }
        guard let base = panelDragBase else { return }
        let groupHalfHeight = panelSize.height / 2 + 100
        let x = max(panelSize.width / 2 + 8, min(viewportSize.width - panelSize.width / 2 - 8, base.x + translation.width))
        let y = max(groupHalfHeight + 52, min(viewportSize.height - groupHalfHeight - 8, base.y + translation.height))
        panelCenter = CGPoint(x: x, y: y)
    }

    func applyFontSize() {
        guard viewportSize != .zero else { return }
        rebuildBreakResult()
        scroller.seek(to: targetOffset(), maxOffset: maxOffset())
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

    var contentHeight: CGFloat {
        CGFloat(breakResult?.lines.count ?? 1) * lineHeight + 24
    }

    func maxOffset() -> CGFloat {
        max(0, contentHeight - panelSize.height + 40)
    }

    /// 当前阅读行在浮窗内的锚点位置（全 App 唯一口径）
    func readLineOffset() -> CGFloat { panelSize.height / 2 }

    /// 游标 → 滚动目标：让当前阅读行停在浮窗竖直居中处
    func targetOffset() -> CGFloat {
        guard let br = breakResult, !br.lines.isEmpty else { return 0 }
        let tokenIdx = max(0, min(engine.cursor - 1, scriptIndex.tokens.count - 1))
        let line = engine.cursor > 0 ? br.lineOfToken[tokenIdx] : 0
        return max(0, CGFloat(line) * lineHeight + lineHeight / 2 - readLineOffset())
    }

    // MARK: - 每帧驱动（TimelineView 调用）

    func tick(now: Date) {
        guard breakResult != nil, viewportSize != .zero else { return }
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

        // 端到端验证日志：每秒一帧「游标 + 滚动偏移」，断言两者都在推进
        if now.timeIntervalSince(lastVerifyLog) >= 1 {
            lastVerifyLog = now
            print("[CueLine-VERIFY] cursor=\(engine.cursor)/\(scriptIndex.tokens.count) offset=\(Int(scroller.offset)) maxOff=\(Int(maxOffset())) lines=\(breakResult?.lines.count ?? -1) target=\(Int(targetOffset())) state=\(state.rawValue) running=\(isRunning) level=\(String(format: "%.2f", micLevel))")
        }
    }

    private var lastTickDate: Date?
    private var lastVerifyLog = Date.distantPast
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
        let readY = readLineOffset()
        let line = Int((scroller.offset + readY) / lineHeight)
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
        let onUnavailable: @MainActor () -> Void = { [weak self] in
            guard let self else { return }
            print("[CueLine] SpeechAnalyzer 不可用，回退 SF")
            // 新引擎彻底不可用（机型/地区不支持等）→ 回退 SF
            self.backend?.stop()
            self.backend = nil
            self.isVoicePreparing = false
            self.statusMessage = "端侧新引擎不可用，已回退兼容引擎。"
            self.startSFFallback(vocabulary: vocab, onCumulative: onCumulative, onLevel: onLevel, onError: onError, onReady: onReady)
        }

        if #available(iOS 26.0, *) {
            let analyzer = SpeechAnalyzerBackend()
            print("[CueLine] 尝试启动 SpeechAnalyzer 引擎")
            analyzer.onReady = onReady
            let started = analyzer.start(
                locale: Locale(identifier: "zh-CN"), contextualStrings: vocab,
                onCumulative: onCumulative, onLevel: onLevel,
                onModelNeeded: { [weak self] in
                    self?.statusMessage = "正在下载端侧语音模型（首次约需几分钟，请保持 Wi-Fi）…"
                    print("[CueLine] SpeechAnalyzer：模型未安装，开始下载")
                },
                onModelProgress: { [weak self] p in
                    self?.statusMessage = String(format: "语音模型下载中 %.0f%%…", p * 100)
                },
                onFinal: {}, onUnavailable: onUnavailable, onError: onError
            )
            if started {
                print("[CueLine] SpeechAnalyzer 引擎已提交启动，等待麦克风 tap 就绪")
                backend = analyzer
                analyzerMode = true
                isVoicePreparing = true
                isEngineActive = false
                isRunning = false
                statusMessage = "正在准备语音识别…"
                return
            }
            print("[CueLine] SpeechAnalyzer 拒绝启动（isAvailable=false）")
        }
        // iOS < 26 或 Analyzer 拒绝：直接 SF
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
            onFinal: {}, onUnavailable: {}, onError: onError
        )
        if started {
            print("[CueLine] SFSpeechRecognizer 兜底引擎已启动")
            backend = sf
            analyzerMode = false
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

    private func handleError(_ msg: String) {
        stopVoice()
        statusMessage = msg.contains("1110")
            ? "识别引擎没有收到声音(1110)：请检查麦克风权限，或稍等几分钟让端侧模型下载完成再试。"
            : msg
    }

    /// 识别累积串 → 引擎（新引擎全量重对齐 / 旧引擎增量）
    private func handleCumulative(_ text: String) {
        lastCumulative = text
        statusMessage = ""
        if analyzerMode {
            engine.consumeFull(cumulative: text, at: Date())
        } else {
            engine.consume(cumulative: text, at: Date())
        }
        print("[CueLine] 识别增量: \"\(text.suffix(24))\" 游标=\(engine.cursor) 状态=\(engine.state.rawValue)")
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
    }

    func dragEnded() {
        scroller.endUserHold()
        lastTickDate = nil
        // 防误触：拖动距离太小（轻点/手抖）不算「换位置」
        guard dragMagnitude >= 24 else { return }
        guard let br = breakResult, !br.lines.isEmpty else { return }
        // 松手后语音追踪从新位置续接（PRD F-05）
        let line = max(0, min(Int((scroller.offset + readLineOffset()) / lineHeight), br.lines.count - 1))
        let token = br.lines[line].first ?? 0
        engine.takeover(cursor: token, currentCumulative: lastCumulative)
        state = .following
    }

    func jumpToParagraph(_ index: Int) {
        let paragraphs = scriptIndex.paragraphs
        guard index >= 0, index < paragraphs.count else { return }
        let startToken = paragraphs[index].lowerBound
        engine.takeover(cursor: startToken, currentCumulative: lastCumulative)
        scroller.seek(to: targetOffset(), maxOffset: maxOffset())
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
        lastTickDate = nil
    }

    /// 一键置顶：停掉旧语音状态，把游标与滚动一起归零
    func jumpToTop() {
        stopVoice()
        engine.reset()
        scroller.reset()
        lastCumulative = ""
        lastTickDate = nil
        state = .waiting
        showToast("已回到开头")
    }

    /// 一键到尾：把游标与滚动一起置到末尾
    func jumpToEnd() {
        guard let br = breakResult, !br.lines.isEmpty else { return }
        stopVoice()
        let lastToken = max(0, scriptIndex.tokens.count - 1)
        engine.takeover(cursor: lastToken, currentCumulative: "")
        scroller.seek(to: maxOffset(), maxOffset: maxOffset())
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
        breakResult = nil
        reset()
        if viewportSize != .zero {
            updateLayout(size: viewportSize)
        }
    }
}
