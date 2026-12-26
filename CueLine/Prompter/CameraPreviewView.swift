import SwiftUI
import AVFoundation

/// 前置摄像头预览（共享 CameraManager 的会话，录制/拍照走同一会话）。
/// 权限被拒或设备占用时降级为黑底提示，绝不阻塞提词功能。
/// V0.0.049：预览改用 BeautyPreviewView（AVSampleBufferDisplayLayer，显示美颜滤镜后的输出帧，与录制同一块 buffer）。
struct CameraPreviewView: View {
    @State private var permissionGranted: Bool?
    private var manager = CameraManager.shared

    var body: some View {
        Group {
            switch permissionGranted {
            case true:
                BeautyPreviewView()
            case false:
                VStack(spacing: 8) {
                    Image(systemName: "video.slash").font(.title)
                    Text("相机不可用（可在设置中开启权限）")
                        .font(.caption)
                }
                .foregroundStyle(.secondary)
            default:
                Color.black
            }
        }
        .onAppear { checkPermission() }
    }

    private func checkPermission() {
        // UI 测试模式：跳过相机（权限弹窗会堵死 UI 自动化）
        if ProcessInfo.processInfo.arguments.contains("-uiTestMode") {
            permissionGranted = false
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            permissionGranted = true
            manager.configureAndStart()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                Task { @MainActor in
                    permissionGranted = granted
                    if granted { manager.configureAndStart() }
                }
            }
        default:
            permissionGranted = false
        }
    }
}
