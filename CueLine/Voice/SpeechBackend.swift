import AVFoundation
import Foundation
import Speech

/// 语音识别后端抽象：产出「累积转写文本」流 + 麦克风音量。
/// 移植改编自 lelanddutcher/open-prompter（MIT License）的 SpeechBackend/
/// SpeechAnalyzerBackend，按 CueLine 引擎需要（累积串而非词列表）裁剪。
@MainActor
protocol SpeechBackend: AnyObject {
    /// 启动识别。返回 false 表示此路不通（调用方换下一个后端）。
    /// - onModelNeeded / onModelProgress：iOS 26+ 端侧模型未安装时触发下载流程
    @discardableResult
    func start(
        locale: Locale,
        contextualStrings: [String],
        onCumulative: @escaping @MainActor (String) -> Void,
        onLevel: @escaping @MainActor (Float) -> Void,
        onModelNeeded: @escaping @MainActor () -> Void,
        onModelProgress: @escaping @MainActor (Double) -> Void,
        onFinal: @escaping @MainActor () -> Void,
        onUnavailable: @escaping @MainActor () -> Void,
        onError: @escaping @MainActor (String) -> Void
    ) -> Bool

    /// 音频链路（麦克风 tap）真正就绪后回调；失败则不会调用，由 onUnavailable/onError 上报
    var onReady: (@MainActor () -> Void)? { get set }
    func stop()
}

// MARK: - 麦克风音量工具

enum MicLevel {
    /// 计算单 buffer 峰值（0~1）
    static func peak(of buffer: AVAudioPCMBuffer) -> Float {
        guard let ch = buffer.floatChannelData?[0] else { return 0 }
        var peak: Float = 0
        for i in 0..<Int(buffer.frameLength) {
            let v = abs(ch[i])
            if v > peak { peak = v }
        }
        return min(1, peak)
    }
}

/// 音量上报节流状态：每次识别会话独立实例，避免全局静态状态串扰
final class MicThrottleState: @unchecked Sendable {
    private let lock = NSLock()
    private var _lastSent: TimeInterval = 0
    var lastSent: TimeInterval {
        get { lock.lock(); defer { lock.unlock() }; return _lastSent }
        set { lock.lock(); defer { lock.unlock() }; _lastSent = newValue }
    }
}

// MARK: - SFSpeechRecognizer 路径（iOS 17~25 全量可用，iOS 26 兜底）

@MainActor
final class SFSpeechBackend: SpeechBackend {
    private var recognizer: SFSpeechRecognizer?
    /// Apple 文档保证 append(_:) 线程安全；held nonisolated 让 tap 队列免主线程跳转
    private nonisolated(unsafe) var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var audioEngine: AVAudioEngine?
    var onReady: (@MainActor () -> Void)?

    init() {}

    @discardableResult
    func start(
        locale: Locale,
        contextualStrings: [String],
        onCumulative: @escaping @MainActor (String) -> Void,
        onLevel: @escaping @MainActor (Float) -> Void,
        onModelNeeded: @escaping @MainActor () -> Void,
        onModelProgress: @escaping @MainActor (Double) -> Void,
        onFinal: @escaping @MainActor () -> Void,
        onUnavailable: @escaping @MainActor () -> Void,
        onError: @escaping @MainActor (String) -> Void
    ) -> Bool {
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else {
            return false
        }
        self.recognizer = recognizer

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        // 仅端侧识别：隐私要求 + 无 60 秒服务端时长上限 + 可离线（PRD 0.3 第 4 条）
        request.requiresOnDeviceRecognition = true
        if !contextualStrings.isEmpty {
            request.contextualStrings = contextualStrings // 稿件词表注入，提升专名识别率
        }
        self.request = request

        task = recognizer.recognitionTask(with: request) { @Sendable result, error in
            let snapshot: (text: String, isFinal: Bool)? = result.map {
                ($0.bestTranscription.formattedString, $0.isFinal)
            }
            let reason = (error as NSError?).map { "\($0.domain) \($0.code): \($0.localizedDescription)" }
            Task { @MainActor in
                if let snap = snapshot { onCumulative(snap.text) }
                if let reason {
                    onError(reason)
                } else if snapshot?.isFinal == true {
                    onFinal()
                }
            }
        }

        #if DEBUG
        if let feedURL = VoiceTestHarness.audioFileURL {
            AudioSessionCoordinator.shared.claimCapture()
            Self.startFileFeedIntoSF(url: feedURL, request: request, onLevel: onLevel)
            print("[CueLine] ⚠️ DEBUG SF 音频回灌（非麦克风）")
            Task { @MainActor in onReady?() }
            return true
        }
        #endif
        guard startAudioTap(request: request, onLevel: onLevel) else {
            print("[CueLine] SFSpeech 麦克风 tap 启动失败")
            stop(); return false
        }
        print("[CueLine] SFSpeech 麦克风 tap 已就绪")
        Task { @MainActor in onReady?() }
        return true
    }

    private func startAudioTap(request: SFSpeechAudioBufferRecognitionRequest,
                               onLevel: @escaping @MainActor (Float) -> Void) -> Bool {
        AudioSessionCoordinator.shared.claimCapture()
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else { return false }
        // @Sendable + nonisolated(unsafe)：音频回调跑在渲染队列（Apple 文档保证 append 线程安全）
        nonisolated(unsafe) let tapRequest = request
        let state = MicThrottleState()
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { @Sendable buffer, _ in
            tapRequest.append(buffer)
            // 音量条节流：最多每 0.12s 上报一次
            let now = ProcessInfo.processInfo.systemUptime
            if now - state.lastSent > 0.12 {
                state.lastSent = now
                let peak = MicLevel.peak(of: buffer)
                Task { @MainActor in onLevel(peak) }
            }
        }
        do { try engine.start() } catch {
            print("[CueLine] SFSpeech AVAudioEngine.start 失败: \(error)")
            input.removeTap(onBus: 0)
            return false
        }
        audioEngine = engine
        return true
    }

    #if DEBUG
    /// 把内置 TTS 音频按实时节奏喂进 SF 识别请求（与麦克风走同一条识别+对齐链路）
    nonisolated private static func startFileFeedIntoSF(
        url: URL,
        request: SFSpeechAudioBufferRecognitionRequest,
        onLevel: @escaping @MainActor (Float) -> Void
    ) {
        nonisolated(unsafe) let feedRequest = request
        nonisolated(unsafe) let feedLevel = onLevel
        Task.detached {
            guard let file = try? AVAudioFile(forReading: url) else { return }
            let frames = AVAudioFrameCount(file.processingFormat.sampleRate / 10)
            while !Task.isCancelled,
                  let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames),
                  (try? file.read(into: buf, frameCount: frames)) != nil,
                  buf.frameLength > 0 {
                feedRequest.append(buf)
                let peak = MicLevel.peak(of: buf)
                Task { @MainActor in feedLevel(peak) }
                try? await Task.sleep(for: .milliseconds(100))
            }
            feedRequest.endAudio()
        }
    }
    #endif

    func stop() {
        request?.endAudio()
        task?.cancel()
        request = nil
        task = nil
        recognizer = nil
        if let engine = audioEngine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            audioEngine = nil
        }
        AudioSessionCoordinator.shared.releaseCapture()
    }
}

// MARK: - SpeechAnalyzer 路径（iOS 26+，端侧新引擎，延迟更低）

@available(iOS 26.0, *)
@MainActor
final class SpeechAnalyzerBackend: SpeechBackend {
    private var analyzer: SpeechAnalyzer?
    private var transcriber: SpeechTranscriber?
    private var inputContinuation: AsyncStream<AnalyzerInput>.Continuation?
    private var resultsTask: Task<Void, Never>?
    private var bringUpTask: Task<Void, Never>?
    private var stopped = false
    private var analyzerEngine: AVAudioEngine?
    var onReady: (@MainActor () -> Void)?

    init() {}

    @discardableResult
    func start(
        locale: Locale,
        contextualStrings: [String],
        onCumulative: @escaping @MainActor (String) -> Void,
        onLevel: @escaping @MainActor (Float) -> Void,
        onModelNeeded: @escaping @MainActor () -> Void,
        onModelProgress: @escaping @MainActor (Double) -> Void,
        onFinal: @escaping @MainActor () -> Void,
        onUnavailable: @escaping @MainActor () -> Void,
        onError: @escaping @MainActor (String) -> Void
    ) -> Bool {
        guard SpeechTranscriber.isAvailable else { return false }
        bringUpTask = Task { [weak self] in
            await self?.bringUp(locale: locale, contextualStrings: contextualStrings,
                                onCumulative: onCumulative, onLevel: onLevel,
                                onModelNeeded: onModelNeeded, onModelProgress: onModelProgress,
                                onFinal: onFinal, onUnavailable: onUnavailable, onError: onError)
        }
        return true
    }

    private func bringUp(
        locale: Locale,
        contextualStrings: [String],
        onCumulative: @escaping @MainActor (String) -> Void,
        onLevel: @escaping @MainActor (Float) -> Void,
        onModelNeeded: @escaping @MainActor () -> Void,
        onModelProgress: @escaping @MainActor (Double) -> Void,
        onFinal: @escaping @MainActor () -> Void,
        onUnavailable: @escaping @MainActor () -> Void,
        onError: @escaping @MainActor (String) -> Void
    ) async {
        guard let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else {
            if !stopped { onUnavailable() }
            return
        }
        if stopped { return }

        let transcriber = SpeechTranscriber(
            locale: supported,
            transcriptionOptions: [],
            reportingOptions: [.volatileResults],   // 只消费 volatile 流式结果（PRD 1.3）
            attributeOptions: [.audioTimeRange]
        )

        // 端侧模型未安装：这是 iOS 26+ 的常态（首次使用）。
        // 现场下载（带进度回调），只有下载失败才回退 SF——SF 在新系统上是半废状态。
        let status = await AssetInventory.status(forModules: [transcriber])
        if stopped { return }
        if status != .installed {
            if !stopped { onModelNeeded() }
            let installed = await self.installModel(transcriber: transcriber, progress: onModelProgress)
            guard installed, !stopped else {
                if !stopped { onUnavailable() }
                return
            }
            let recheck = await AssetInventory.status(forModules: [transcriber])
            if recheck != .installed {
                if !stopped { onUnavailable() }
                return
            }
        }

        // 稿件词表偏置（PRD 1.3：vocabulary 注入）
        let context = AnalysisContext()
        if !contextualStrings.isEmpty {
            context.contextualStrings = [.general: contextualStrings]
        }

        // 引擎要求的音频格式与麦克风原始格式通常不同，必须逐 buffer 转换，
        // 否则 transcriber.results 会静默无结果（PRD 1.3 警告过这个坑）
        guard let analyzerFormat = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            if !stopped { onUnavailable() }
            return
        }
        if stopped { return }

        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        let analyzer = SpeechAnalyzer(
            inputSequence: stream,
            modules: [transcriber],
            analysisContext: context
        )
        if stopped {
            continuation.finish()
            return
        }

        // 音频来源：DEBUG 音频回灌（端到端验证）或麦克风
        #if DEBUG
        if let feedURL = VoiceTestHarness.audioFileURL {
            // 关键：回灌不走麦克风，但 SpeechAnalyzer 依赖已激活的音频会话才能产出结果
            // （此前靠相机音频输入的副作用激活，挪走后必须显式激活）
            AudioSessionCoordinator.shared.claimCapture()
            print("[CueLine] ⚠️ DEBUG 音频回灌模式（非麦克风路径）")
            Self.startFileFeed(url: feedURL, analyzerFormat: analyzerFormat, into: continuation)
            Task { @MainActor in onReady?() }
        } else if startAudioTap(analyzerFormat: analyzerFormat, into: continuation, onLevel: onLevel) {
            // 麦克风就绪
        } else {
            continuation.finish()
            teardownPartial()
            if !stopped { onUnavailable() }
            return
        }
        #else
        guard startAudioTap(analyzerFormat: analyzerFormat, into: continuation, onLevel: onLevel) else {
            continuation.finish()
            teardownPartial()
            if !stopped { onUnavailable() }
            return
        }
        #endif

        self.transcriber = transcriber
        self.analyzer = analyzer
        self.inputContinuation = continuation

        let backend = self
        resultsTask = Task.detached { [weak transcriber] in
            guard let transcriber else { return }
            do {
                for try await result in transcriber.results {
                    let text = String(result.text.characters)
                    await backend.deliver { onCumulative(text) }
                }
                await backend.deliver { onFinal() }
            } catch {
                await backend.deliver { onError("SpeechAnalyzer: \(String(describing: error))") }
            }
        }
    }

    private func deliver(_ action: @MainActor () -> Void) {
        guard !stopped else { return }
        action()
    }

    private func startAudioTap(
        analyzerFormat: AVAudioFormat,
        into continuation: AsyncStream<AnalyzerInput>.Continuation,
        onLevel: @escaping @MainActor (Float) -> Void
    ) -> Bool {
        AudioSessionCoordinator.shared.claimCapture()
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let micFormat = input.outputFormat(forBus: 0)
        guard micFormat.sampleRate > 0 else { return false }

        let converter: AVAudioConverter?
        if micFormat == analyzerFormat {
            converter = nil
        } else {
            guard let built = AVAudioConverter(from: micFormat, to: analyzerFormat) else { return false }
            built.primeMethod = .none
            converter = built
        }

        // @Sendable + nonisolated(unsafe)：音频回调跑在渲染队列
        nonisolated(unsafe) let tapConverter = converter
        nonisolated(unsafe) let tapFormat = analyzerFormat
        nonisolated(unsafe) let tapContinuation = continuation
        let throttle = MicThrottleState()
        print("[CueLine] 麦克风 tap 安装: mic=\(micFormat.sampleRate)Hz -> analyzer=\(analyzerFormat.sampleRate)Hz converter=\(converter != nil)")
        input.installTap(onBus: 0, bufferSize: 4096, format: micFormat) { @Sendable buffer, _ in
            let now = ProcessInfo.processInfo.systemUptime
            if now - throttle.lastSent > 0.12 {
                throttle.lastSent = now
                let peak = MicLevel.peak(of: buffer)
                Task { @MainActor in onLevel(peak) }
            }
            guard let tapConverter else {
                tapContinuation.yield(AnalyzerInput(buffer: buffer))
                return
            }
            guard let converted = Self.convert(buffer, using: tapConverter, to: tapFormat) else { return }
            tapContinuation.yield(AnalyzerInput(buffer: converted))
        }
        do { try engine.start() } catch {
            print("[CueLine] SpeechAnalyzer AVAudioEngine.start 失败: \(error)")
            input.removeTap(onBus: 0)
            return false
        }
        analyzerEngine = engine
        print("[CueLine] SpeechAnalyzer 麦克风 tap 已就绪")
        Task { @MainActor in onReady?() }
        return true
    }

    /// DEBUG：把内置 TTS 音频按实时节奏回灌进识别引擎（替代麦克风，走同一条生产链路）
    nonisolated static func startFileFeed(
        url: URL,
        analyzerFormat: AVAudioFormat,
        into continuation: AsyncStream<AnalyzerInput>.Continuation
    ) {
        Task.detached {
            print("[CueLine-VERIFY] 音频回灌开始: \(url.lastPathComponent)")
            guard let file = try? AVAudioFile(forReading: url) else {
                print("[CueLine-VERIFY] 音频文件打开失败")
                continuation.finish()
                return
            }
            let fileFormat = file.processingFormat
            let converter = AVAudioConverter(from: fileFormat, to: analyzerFormat)
            let chunkFrames = AVAudioFrameCount(fileFormat.sampleRate * 0.1)
            var chunks = 0
            while !Task.isCancelled {
                guard let inBuf = AVAudioPCMBuffer(pcmFormat: fileFormat, frameCapacity: chunkFrames) else { break }
                do { try file.read(into: inBuf, frameCount: chunkFrames) } catch { break }
                if inBuf.frameLength == 0 { break } // 读到结尾
                if let converter {
                    guard let out = convert(inBuf, using: converter, to: analyzerFormat) else { continue }
                    continuation.yield(AnalyzerInput(buffer: out))
                } else {
                    continuation.yield(AnalyzerInput(buffer: inBuf))
                }
                chunks += 1
                if chunks % 10 == 0 {
                    print("[CueLine-VERIFY] feed chunk=\(chunks)/284")
                }
                try? await Task.sleep(for: .milliseconds(100)) // 实时节流
            }
            print("[CueLine-VERIFY] 音频回灌结束 chunks=\(chunks)")
            continuation.finish()
        }
    }

    /// 单个 buffer 的格式转换（输出容量按采样率比例放大，避免截断）
    nonisolated static func convert(
        _ buffer: AVAudioPCMBuffer,
        using converter: AVAudioConverter,
        to format: AVAudioFormat
    ) -> AVAudioPCMBuffer? {
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up))
        guard capacity > 0,
              let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var consumed = false
        var conversionError: NSError?
        let status = converter.convert(to: output, error: &conversionError) { _, inputStatus in
            if consumed {
                inputStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            inputStatus.pointee = .haveData
            return buffer
        }
        guard status != .error else { return nil }
        return output
    }

    /// 下载端侧语音模型（阻塞直到完成；进度经 progress 回调上报）
    private func installModel(
        transcriber: SpeechTranscriber,
        progress: @escaping @MainActor (Double) -> Void
    ) async -> Bool {
        guard let request = try? await AssetInventory.assetInstallationRequest(supporting: [transcriber]) else {
            return false
        }
        // 轮询下载进度（Progress KVO 在跨并发域时易踩坑，轮询简单可靠）
        let monitor = Task { [weak self] in
            while !Task.isCancelled {
                await MainActor.run {
                    progress(request.progress.fractionCompleted)
                }
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
        defer { monitor.cancel() }
        do {
            try await request.downloadAndInstall()
            return true
        } catch {
            return false
        }
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        bringUpTask?.cancel()
        bringUpTask = nil
        teardownPartial()
    }

    private func teardownPartial() {
        resultsTask?.cancel()
        resultsTask = nil
        if let engine = analyzerEngine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            analyzerEngine = nil
        }
        inputContinuation?.finish()
        inputContinuation = nil
        if let analyzer {
            Task { try? await analyzer.finalizeAndFinishThroughEndOfInput() }
        }
        analyzer = nil
        transcriber = nil
        AudioSessionCoordinator.shared.releaseCapture()
    }
}

// MARK: - 音频会话协调

@MainActor
final class AudioSessionCoordinator {
    static let shared = AudioSessionCoordinator()
    private var claimCount = 0

    func claimCapture() {
        claimCount += 1
        guard claimCount == 1 else { return }
        let session = AVAudioSession.sharedInstance()
        do {
            // 对齐 Open Prompter（MIT）已验证配置：videoRecording 模式保留 iOS 语音增强/AGC，
            // .measurement 会关掉所有语音处理导致 SFSpeechRecognizer 收不到可识别的声音。
            try session.setCategory(
                .playAndRecord,
                mode: .videoRecording,
                options: [.allowBluetoothHFP, .allowBluetoothA2DP, .defaultToSpeaker]
            )
            try session.setActive(true)
        } catch {
            // 启动失败由引擎 start 的错误路径兜底上报
        }
    }

    func releaseCapture() {
        claimCount = max(0, claimCount - 1)
        if claimCount == 0 {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
}
