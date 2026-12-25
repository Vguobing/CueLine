import AVFoundation
import Photos
import SwiftUI

/// 相机管理器：预览 + 人像录制 + 拍照（PRD F-14 的 1.0 最小实现）。
/// 录制的是干净的前置摄像头画面（提词画面不烧录进成片，PRD 规范）。
@MainActor
@Observable
final class CameraManager: NSObject {
    static let shared = CameraManager()

    let session = AVCaptureSession()
    private let movieOutput = AVCaptureMovieFileOutput()
    private let photoOutput = AVCapturePhotoOutput()
    private var configured = false
    private var audioInput: AVCaptureDeviceInput?

    private(set) var isRecording = false
    private(set) var isPaused = false
    private(set) var recordingStartDate: Date?
    var statusText: String = ""

    func configureAndStart() {
        guard !configured else { return }
        configured = true
        // 音频会话先于相机会话配置并激活（.playAndRecord），
        // 之后语音识别与录制共享该会话，避免运行中重配导致录制中断/识别失效
        AudioSessionCoordinator.shared.claimCapture()
        session.beginConfiguration()
        // 不让相机会话覆盖共享音频会话（对齐 Open Prompter：语音识别独占配置）
        session.automaticallyConfiguresApplicationAudioSession = false
        session.sessionPreset = .high
        if let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front),
           let input = try? AVCaptureDeviceInput(device: device),
           session.canAddInput(input) {
            session.addInput(input)
        } else {
            session.commitConfiguration()
            statusText = "相机不可用"
            return
        }
        // 麦克风音频输入常驻：录制带声音的前提。
        // 与语音识别（AVAudioEngine）通过共享的 .playAndRecord 音频会话共存（iOS 支持多消费者）。
        // 注意：音频会话必须在相机会话启动前配置好（AudioSessionCoordinator 在跟读启动时已处理）。
        if let mic = AVCaptureDevice.default(for: .audio),
           let micIn = try? AVCaptureDeviceInput(device: mic),
           session.canAddInput(micIn) {
            session.addInput(micIn)
            audioInput = micIn
        }
        if session.canAddOutput(movieOutput) { session.addOutput(movieOutput) }
        if session.canAddOutput(photoOutput) { session.addOutput(photoOutput) }
        session.commitConfiguration()
        nonisolated(unsafe) let s = session
        Task.detached { s.startRunning() }
    }

    // MARK: 录制

    func startRecording() {
        guard !isRecording else { return }
        if movieOutput.isRecording { return }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("CueLine_\(Int(Date().timeIntervalSince1970)).mov")
        guard session.isRunning else {
            statusText = "录制失败：相机尚未就绪，请稍后再试"
            return
        }
        // 录制带声音的前提：音频会话必须处于激活状态（确认可录制后再 claim，避免失败时引用计数泄漏）
        AudioSessionCoordinator.shared.claimCapture()
        movieOutput.startRecording(to: url, recordingDelegate: self)
        isRecording = true
        isPaused = false
        recordingStartDate = Date()
    }

    func togglePause() {
        guard isRecording else { return }
        if #available(iOS 18.0, *) {
            if movieOutput.isRecordingPaused {
                movieOutput.resumeRecording()
                isPaused = movieOutput.isRecordingPaused
            } else {
                movieOutput.pauseRecording()
                isPaused = movieOutput.isRecordingPaused
            }
        } else {
            statusText = "此系统版本不支持暂停录制"
        }
    }

    func stopRecording() {
        guard isRecording else { return }
        movieOutput.stopRecording() // 结束回调里存相册
        isRecording = false
        isPaused = false
        recordingStartDate = nil
    }

    func capturePhoto() {
        guard session.outputs.contains(photoOutput) else { return }
        let settings = AVCapturePhotoSettings()
        photoOutput.capturePhoto(with: settings, delegate: self)
    }
}

extension CameraManager: AVCaptureFileOutputRecordingDelegate, AVCapturePhotoCaptureDelegate {
    nonisolated func fileOutput(
        _ output: AVCaptureFileOutput,
        didFinishRecordingTo outputFileURL: URL,
        from connections: [AVCaptureConnection],
        error: Error?
    ) {
        Task { @MainActor in
            // 录制结束后释放音频会话（把麦克风状态还给语音识别）
            AudioSessionCoordinator.shared.releaseCapture()
            if let error {
                print("[CueLine] 录制失败: \(error.localizedDescription)")
                statusText = "录制失败：\(error.localizedDescription)"
                return
            }
            // 音轨验证：日志输出视频轨/音频轨数量（证明录制带声音）
            let asset = AVURLAsset(url: outputFileURL)
            if let video = try? await asset.loadTracks(withMediaType: .video).count,
               let audio = try? await asset.loadTracks(withMediaType: .audio).count,
               let duration = try? await asset.load(.duration) {
                print("[CueLine-VERIFY] 录制文件音轨验证: 视频轨=\(video) 音频轨=\(audio) 时长=\(String(format: "%.1f", CMTimeGetSeconds(duration)))s")
            }
            saveVideoToPhotos(url: outputFileURL)
        }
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

    nonisolated func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishProcessingPhoto photo: AVCapturePhoto,
        error: Error?
    ) {
        // 在非隔离上下文先取数据，再跳主线程（避免跨域传递非 Sendable 的 photo）
        let data = photo.fileDataRepresentation()
        let photoError = error
        Task { @MainActor in
            if let photoError {
                statusText = "拍照失败：\(photoError.localizedDescription)"
                return
            }
            guard let data, let image = UIImage(data: data) else {
                statusText = "拍照失败：无图像数据"
                return
            }
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
                guard status == .authorized || status == .limited else {
                    Task { @MainActor in self.statusText = "相册权限被拒" }
                    return
                }
                PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.creationRequestForAsset(from: image)
                } completionHandler: { ok, error in
                    Task { @MainActor in
                        if !ok { self.statusText = error.map { "保存失败：\($0.localizedDescription)" } ?? "保存失败" }
                    }
                }
            }
        }
    }
}
