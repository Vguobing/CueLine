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

    private(set) var isRecording = false
    private(set) var isPaused = false
    var statusText: String = ""

    func configureAndStart() {
        guard !configured else { return }
        configured = true
        session.beginConfiguration()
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
        // 麦克风音频输入：让录制的视频带声音（与语音识别共用麦克风，iOS 支持多消费者）
        if let mic = AVCaptureDevice.default(for: .audio),
           let micIn = try? AVCaptureDeviceInput(device: mic),
           session.canAddInput(micIn) {
            session.addInput(micIn)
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
        movieOutput.startRecording(to: url, recordingDelegate: self)
        isRecording = true
        isPaused = false
    }

    func togglePause() {
        guard isRecording else { return }
        if #available(iOS 18.0, *) {
            if movieOutput.isRecordingPaused {
                movieOutput.resumeRecording()
                isPaused = false
            } else {
                movieOutput.pauseRecording()
                isPaused = true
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
            if let error {
                statusText = "录制失败：\(error.localizedDescription)"
                return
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
                    self.statusText = ok ? "视频已存入相册" : (error.map { "保存失败：\($0.localizedDescription)" } ?? "保存失败")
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
                    PHAssetChangeRequest.creationRequestForAsset(from: UIImage(data: data)!)
                } completionHandler: { ok, error in
                    Task { @MainActor in
                        self.statusText = ok ? "照片已存入相册" : (error.map { "保存失败：\($0.localizedDescription)" } ?? "保存失败")
                    }
                }
            }
        }
    }
}
