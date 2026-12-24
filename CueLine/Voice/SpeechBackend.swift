import AVFoundation
import Foundation
import Speech

/// 语音识别后端抽象：产出「累积转写文本」流。
/// 移植改编自 lelanddutcher/open-prompter（MIT License）的 SpeechBackend/
/// SpeechAnalyzerBackend，按 CueLine 引擎需要（累积串而非词列表）裁剪。
@MainActor
protocol SpeechBackend: AnyObject {
    /// 启动识别。返回 false 表示此路不通（调用方换下一个后端）。
    /// iOS 26 后端的可用性探测是异步的：启动后发现不可用会回调 onUnavailable。
    @discardableResult
    func start(
        locale: Locale,
        contextualStrings: [String],
        onCumulative: @escaping @MainActor (String) -> Void,
        onFinal: @escaping @MainActor () -> Void,
        onUnavailable: @escaping @MainActor () -> Void,
        onError: @escaping @MainActor (String) -> Void
    ) -> Bool

    func stop()
}

// MARK: - SFSpeechRecognizer 路径（iOS 17~25 全量可用，iOS 26 兜底）

@MainActor
final class SFSpeechBackend: SpeechBackend {
    private var recognizer: SFSpeechRecognizer?
    /// Apple 文档保证 append(_:) 线程安全；held nonisolated 让 tap 队列免主线程跳转
    private nonisolated(unsafe) var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var audioEngine: AVAudioEngine?

    init() {}

    @discardableResult
    func start(
        locale: Locale,
        contextualStrings: [String],
        onCumulative: @escaping @MainActor (String) -> Void,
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

        task = recognizer.recognitionTask(with: request) { result, error in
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

        guard startAudioTap(request: request) else { stop(); return false }
        return true
    }

    private func startAudioTap(request: SFSpeechAudioBufferRecognitionRequest) -> Bool {
        AudioSessionCoordinator.shared.claimCapture()
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else { return false }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak request] buffer, _ in
            request?.append(buffer)
        }
        do { try engine.start() } catch {
            input.removeTap(onBus: 0)
            return false
        }
        audioEngine = engine
        return true
    }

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

    init() {}

    @discardableResult
    func start(
        locale: Locale,
        contextualStrings: [String],
        onCumulative: @escaping @MainActor (String) -> Void,
        onFinal: @escaping @MainActor () -> Void,
        onUnavailable: @escaping @MainActor () -> Void,
        onError: @escaping @MainActor (String) -> Void
    ) -> Bool {
        guard SpeechTranscriber.isAvailable else { return false }
        bringUpTask = Task { [weak self] in
            await self?.bringUp(locale: locale, contextualStrings: contextualStrings,
                                onCumulative: onCumulative, onFinal: onFinal,
                                onUnavailable: onUnavailable, onError: onError)
        }
        return true
    }

    private func bringUp(
        locale: Locale,
        contextualStrings: [String],
        onCumulative: @escaping @MainActor (String) -> Void,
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

        // 端侧模型未安装：不阻塞启动（后台下载供下次使用），本次回退 SF
        let status = await AssetInventory.status(forModules: [transcriber])
        if stopped { return }
        if status != .installed {
            Task { [weak self] in await self?.installInBackground(transcriber: transcriber) }
            if !stopped { onUnavailable() }
            return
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

        guard startAudioTap(analyzerFormat: analyzerFormat, into: continuation) else {
            continuation.finish()
            teardownPartial()
            if !stopped { onUnavailable() }
            return
        }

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
        into continuation: AsyncStream<AnalyzerInput>.Continuation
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

        input.installTap(onBus: 0, bufferSize: 1024, format: micFormat) { buffer, _ in
            guard let converter else {
                continuation.yield(AnalyzerInput(buffer: buffer))
                return
            }
            guard let converted = Self.convert(buffer, using: converter, to: analyzerFormat) else { return }
            continuation.yield(AnalyzerInput(buffer: converted))
        }
        do { try engine.start() } catch {
            input.removeTap(onBus: 0)
            return false
        }
        self.analyzerEngine = engine
        return true
    }

    private var analyzerEngine: AVAudioEngine?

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

    /// 后台静默下载端侧模型（供下次启动使用；本次已回退 SF）
    private func installInBackground(transcriber: SpeechTranscriber) async {
        guard let request = try? await AssetInventory.assetInstallationRequest(supporting: [transcriber]) else { return }
        try? await request.downloadAndInstall()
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
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .duckOthers])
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
