import SwiftUI
import AVFoundation

/// 前置摄像头预览（共享 CameraManager 的会话，录制/拍照走同一会话）。
/// 权限被拒或设备占用时降级为黑底提示，绝不阻塞提词功能。
struct CameraPreviewView: View {
    @State private var permissionGranted: Bool?
    private var manager = CameraManager.shared

    var body: some View {
        Group {
            switch permissionGranted {
            case true:
                CameraLayerView(session: manager.session)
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

    /// 初始化相机（外部触发录制前必须调用）
    func ensureReady() {
        checkPermission()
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

struct CameraLayerView: UIViewRepresentable {
    let session: AVCaptureSession

    final class PreviewUIView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    func makeUIView(context: Context) -> PreviewUIView {
        let view = PreviewUIView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        // 前置镜像：和照镜子一样自然
        view.previewLayer.connection?.automaticallyAdjustsVideoMirroring = false
        view.previewLayer.connection?.isVideoMirrored = true
        return view
    }

    func updateUIView(_ uiView: PreviewUIView, context: Context) {}
}
