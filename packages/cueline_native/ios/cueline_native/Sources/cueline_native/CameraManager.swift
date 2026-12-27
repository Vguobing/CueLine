import AVFoundation
import AudioToolbox
import CoreMedia
import Photos
import UIKit

/// 相机管理器：预览 + 人像录制 + 拍照（PRD F-14 的 1.0 最小实现）。
/// 录制的是干净的前置摄像头画面（提词画面不烧录进成片，PRD 规范）。
@MainActor
final class CameraManager: NSObject {
    static let shared = CameraManager()

    let session = AVCaptureSession()
    /// 美颜采集引擎（V0.0.049）：Video/AudioDataOutput → 滤镜 → 预览（AVSampleBufferDisplayLayer）/
    /// AVAssetWriter 录制（暂停/继续 PTS 重排）/ 拍照共用同一滤镜链与同一输出帧（所见即所得）
    private let engine = BeautyCaptureEngine()
    /// 会话启停串行队列（V0.0.048）：startRunning / stopRunning 都是阻塞调用，放后台串行队列执行，
    /// 既不动主线程，也保证「停 → 再启」按调用顺序排队（快速切页不会互相抢跑）
    private let sessionQueue = DispatchQueue(label: "com.cueline.camera.session", qos: .userInitiated)
    private var configured = false
    private var configFailed = false
    /// stopRunning 时正在录制：先 stopRecording 收尾保存，录制完成回调里再真正停会话
    private var pendingStopAfterRecording = false
    private var audioInput: AVCaptureDeviceInput?

    private(set) var isRecording = false { didSet { if oldValue != isRecording { notifyStateChanged() } } }
    private(set) var isPaused = false { didSet { if oldValue != isPaused { notifyStateChanged() } } }
    private(set) var recordingStartDate: Date?
    /// 录制暂停计时：当前暂停开始时刻（nil = 未暂停）
    private var pauseStartDate: Date?
    /// 录制暂停计时：已结束的暂停区间累计秒数
    private var accumulatedPause: TimeInterval = 0
    var statusText: String = "" { didSet { if oldValue != statusText { notifyStateChanged() } } }

    /// Flutter 插件桥接：状态变化回调（主线程；Flutter 侧据此推送 cueline/camera_events 的 state 事件）
    var onStateChange: (() -> Void)?
    /// Flutter 插件桥接：拍照保存结果回调（主线程）
    var onPhotoResult: ((Bool, String?) -> Void)?

    private func notifyStateChanged() {
        onStateChange?()
    }

    override init() {
        super.init()
        // 引擎回调（captureQueue 线程）→ 主线程收尾：音频会话释放 / 停会话 / 验证日志 / RMS / 存相册
        engine.onRecordingFinished = { [weak self] url, error in
            Task { @MainActor in self?.finishRecording(url: url, error: error) }
        }
        engine.onStatusText = { [weak self] text in
            Task { @MainActor in self?.statusText = text }
        }
        engine.onPhotoCaptured = { [weak self] cgImage, errorText in
            Task { @MainActor in self?.handlePhotoCaptured(cgImage: cgImage, errorText: errorText) }
        }
    }

    /// 配置相机会话并开始预览（幂等）：
    /// - 首次（权限通过后）：搭会话 + 启动；
    /// - 已配置过（从文稿/设置页、全屏提词台、编辑页回来）：只补一次 startRunning 恢复预览（V0.0.048 卡顿修复）
    func configureAndStart() {
        if configured {
            startRunningIfNeeded()
            return
        }
        guard !configFailed else { return }
        // 音频会话先于相机会话配置并激活（.playAndRecord），
        // 之后语音识别与录制共享该会话，避免运行中重配导致录制中断/识别失效
        AudioSessionCoordinator.shared.claimCapture()
        session.beginConfiguration()
        // 不让相机会话覆盖共享音频会话（对齐 Open Prompter：语音识别独占配置）
        session.automaticallyConfiguresApplicationAudioSession = false
        // 美颜 V1：固定 1080p（1080×1920 竖屏，滤镜只跑一次三路共用）；不支持时退回 .high（输出尺寸按 buffer 实际尺寸读取）
        session.sessionPreset = session.canSetSessionPreset(.hd1920x1080) ? .hd1920x1080 : .high
        if let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front),
           let input = try? AVCaptureDeviceInput(device: device),
           session.canAddInput(input) {
            session.addInput(input)
        } else {
            session.commitConfiguration()
            // 与开头 claimCapture 配对释放：配置失败也不能把音频会话永久钉在激活态
            AudioSessionCoordinator.shared.releaseCapture()
            configFailed = true
            statusText = "相机不可用"
            return
        }
        // 麦克风音频输入常驻：录制带声音的前提。
        // 与语音识别（AVAudioEngine）通过共享的 .playAndRecord 音频会话共存（iOS 支持多消费者）。
        // 注意：音频会话必须在相机会话启动前配置好（本方法开头 claimCapture 已配好 .playAndRecord 类别，末尾配对 releaseCapture）。
        if let mic = AVCaptureDevice.default(for: .audio),
           let micIn = try? AVCaptureDeviceInput(device: mic),
           session.canAddInput(micIn) {
            session.addInput(micIn)
            audioInput = micIn
        }
        if !engine.attach(to: session) {
            print("[CueLine-VERIFY] 美颜管线挂载失败：无法添加视频数据输出")
        }
        session.commitConfiguration()
        configured = true
        startRunningIfNeeded()
        // 与开头 claimCapture 配对释放：这里只为相机会话启动前配好 .playAndRecord 类别，
        // 之后谁真正用麦克风谁再 claim（语音识别 start 时 claim / stop 时 release；
        // 录制 startRecording 时 claim / 录制结束回调里 release），避免引用计数泄漏把会话永久钉在激活态
        AudioSessionCoordinator.shared.releaseCapture()
    }

    /// 已配置过（权限通过、会话搭好）才恢复运行；未配置（权限被拒 / UI 测试模式）时什么都不做
    func resumeIfConfigured() {
        guard configured else { return }
        startRunningIfNeeded()
    }

    // MARK: 美颜（V0.0.049）

    /// 美颜参数（面板 4 个 @AppStorage 键）→ 引擎每帧读取的锁快照；下一帧即时生效（含录制中）
    func setBeauty(_ settings: BeautySettings) {
        engine.setSettings(settings)
    }

    /// 预览层挂接 / 摘除（BeautyPreviewView）
    func attachPreview(_ layer: AVSampleBufferDisplayLayer?) {
        engine.attachPreview(layer)
    }

    /// 停掉相机会话（离开拍摄页 / 进全屏提词台 / 打开编辑页时调用，V0.0.048 卡顿修复）：
    /// 后台串行队列 `session.stopRunning()`，把相机硬件与预览管线释放，避免离开拍摄页后空转拖慢其它页面。
    /// 正在录制时不粗暴打断：先 stopRecording() 收尾保存，录制完成回调里再真正停会话。
    func stopRunning() {
        guard configured else { return }
        if isRecording {
            pendingStopAfterRecording = true
            stopRecording()
            return
        }
        performStop()
    }

    /// 起点：`configureAndStart` 已配置时只补 startRunning；幂等（已在跑就不动）且非阻塞
    private func startRunningIfNeeded() {
        nonisolated(unsafe) let s = session
        sessionQueue.async {
            guard !s.isRunning else { return }
            s.startRunning()
            print("[CueLine] camera started")
            print("[CueLine-VERIFY] 相机 startRunning 完成")
        }
    }

    /// 真正停会话（后台串行队列；与 startRunningIfNeeded 同一队列保证顺序）
    private func performStop() {
        engine.reset() // 清 latestImage、flush 预览、重置帧间隔基准
        nonisolated(unsafe) let s = session
        sessionQueue.async {
            guard s.isRunning else { return }
            s.stopRunning()
            print("[CueLine] camera stopped")
            print("[CueLine-VERIFY] 相机 stopRunning 完成")
        }
    }

    // MARK: 录制（V0.0.049：AVAssetWriter 自建录制，与预览同一滤镜链同一输出帧）

    func startRecording() {
        guard !isRecording else { return }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("CueLine_\(Int(Date().timeIntervalSince1970)).mov")
        guard session.isRunning else {
            statusText = "录制失败：相机尚未就绪，请稍后再试"
            return
        }
        // 录制带声音的前提：音频会话必须处于激活状态（确认可录制后再 claim，避免失败时引用计数泄漏）
        AudioSessionCoordinator.shared.claimCapture()
        engine.startRecording(to: url)
        isRecording = true
        isPaused = false
        recordingStartDate = Date()
        pauseStartDate = nil
        accumulatedPause = 0
    }

    /// 暂停 / 继续（iOS 17+ 全支持）：暂停区间音视频帧丢弃，恢复后 PTS 整体前移；elapsed 同步扣除
    func togglePause() {
        guard isRecording else { return }
        if isPaused {
            engine.resume()
            isPaused = false
            if let pauseStart = pauseStartDate {
                accumulatedPause += Date().timeIntervalSince(pauseStart)
                pauseStartDate = nil
            }
        } else {
            engine.pause()
            isPaused = true
            pauseStartDate = Date()
        }
    }

    func stopRecording() {
        guard isRecording else { return }
        engine.stop() // 结束回调（finishRecording）里存相册
        isRecording = false
        isPaused = false
        recordingStartDate = nil
        pauseStartDate = nil
        accumulatedPause = 0
    }

    /// 已录制时长（秒）：扣除暂停区间（暂停中数字冻结，不随墙钟增长）。
    func elapsed(now: Date) -> TimeInterval {
        guard let start = recordingStartDate else { return 0 }
        var paused = accumulatedPause
        if let pauseStart = pauseStartDate {
            paused += max(0, now.timeIntervalSince(pauseStart))
        }
        return max(0, now.timeIntervalSince(start) - paused)
    }

    /// 拍照（V0.0.049）：最新滤镜帧 → CGImage → 存相册（与预览/录制同一滤镜链；1080p 单帧）
    func capturePhoto() {
        engine.capturePhoto()
    }

    private func handlePhotoCaptured(cgImage: UncheckedSendableBox<CGImage>?, errorText: String?) {
        if let errorText {
            statusText = errorText
            onPhotoResult?(false, errorText)
            return
        }
        guard let cgImage else {
            statusText = "拍照失败：无图像数据"
            onPhotoResult?(false, "拍照失败：无图像数据")
            return
        }
        let image = UIImage(cgImage: cgImage.value, scale: 1, orientation: .up)
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                Task { @MainActor in
                    self.statusText = "相册权限被拒"
                    self.onPhotoResult?(false, "相册权限被拒")
                }
                return
            }
            PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAsset(from: image)
            } completionHandler: { ok, error in
                Task { @MainActor in
                    if !ok {
                        let msg = error.map { "保存失败：\($0.localizedDescription)" } ?? "保存失败"
                        self.statusText = msg
                        self.onPhotoResult?(false, msg)
                    } else {
                        self.onPhotoResult?(true, nil)
                    }
                }
            }
        }
    }
}

extension CameraManager {
    /// 录制结束收尾（MainActor；由 engine.onRecordingFinished 转投）：整段搬自旧 fileOutput(_:didFinishRecordingTo:...)，
    /// 验证日志字符串一字不改。
    private func finishRecording(url outputFileURL: URL, error: Error?) {
        // 录制结束后释放音频会话（把麦克风状态还给语音识别）
        AudioSessionCoordinator.shared.releaseCapture()
        // 离开页面时正在录制：录制文件已收尾（下面照常存相册），这里再真正停会话
        if pendingStopAfterRecording {
            pendingStopAfterRecording = false
            performStop()
        }
        if let error {
            print("[CueLine] 录制失败: \(error.localizedDescription)")
            statusText = "录制失败：\(error.localizedDescription)"
            return
        }
        Task { @MainActor in
            // 音轨验证：日志输出视频轨/音频轨数量（证明录制带声音）
            let asset = AVURLAsset(url: outputFileURL)
            if let video = try? await asset.loadTracks(withMediaType: .video).count,
               let audio = try? await asset.loadTracks(withMediaType: .audio).count,
               let duration = try? await asset.load(.duration) {
                print("[CueLine-VERIFY] 录制文件音轨验证: 视频轨=\(video) 音频轨=\(audio) 时长=\(String(format: "%.1f", CMTimeGetSeconds(duration)))s")
            }
            // 静音验证（只看日志，不改保存流程）：读音频轨 PCM 算 RMS。
            // 口径：RMS = sqrt(平均(样本²))，样本为归一化到 0…1 的振幅均方根（Float32 满幅 = ±1）；
            // 全静音 ≈ 0，正常说话通常 > 0.01，< 0.002 视为疑似静音。
            if let rms = await Self.audioRMS(of: outputFileURL) {
                print("[CueLine-VERIFY] 录制音频 RMS=\(String(format: "%.4f", rms))（\(rms < 0.002 ? "疑似静音" : "有声")）")
            } else {
                print("[CueLine-VERIFY] 录制音频 RMS 读取失败（无法读出音频轨 PCM）")
            }
            saveVideoToPhotos(url: outputFileURL)
        }
    }

    /// 用 AVAssetReader 读音频轨 PCM（32-bit float 线性 PCM）算归一化 RMS；读不到音频返回 nil。
    nonisolated private static func audioRMS(of url: URL) async -> Float? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
              let reader = try? AVAssetReader(asset: asset) else { return nil }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }

        var sumSquares = 0.0
        var sampleCount = 0
        let floatSize = MemoryLayout<Float>.size
        while let sampleBuffer = output.copyNextSampleBuffer() {
            guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { continue }
            let length = CMBlockBufferGetDataLength(blockBuffer)
            guard length >= floatSize else { continue }
            var data = Data(count: length)
            let copyStatus: OSStatus = data.withUnsafeMutableBytes { raw in
                guard let base = raw.baseAddress else { return -1 }
                return CMBlockBufferCopyDataBytes(blockBuffer, atOffset: 0, dataLength: length, destination: base)
            }
            guard copyStatus == kCMBlockBufferNoErr else { continue }
            data.withUnsafeBytes { raw in
                let count = length / floatSize
                for i in 0..<count {
                    let v = Double(raw.loadUnaligned(fromByteOffset: i * floatSize, as: Float.self))
                    sumSquares += v * v
                }
            }
            sampleCount += length / floatSize
        }
        reader.cancelReading()
        guard sampleCount > 0 else { return nil }
        return Float((sumSquares / Double(sampleCount)).squareRoot())
    }

    nonisolated private func saveVideoToPhotos(url: URL) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                Task { @MainActor in self.statusText = "相册权限被拒，视频保留在临时目录" }
                return
            }
            PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
            } completionHandler: { ok, error in
                Task { @MainActor in
                    // 成功不打扰；仅失败时上屏提示
                    if !ok { self.statusText = error.map { "保存失败：\($0.localizedDescription)" } ?? "保存失败" }
                }
            }
        }
    }
}
