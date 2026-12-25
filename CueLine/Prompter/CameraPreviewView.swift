import SwiftUI
import AVFoundation

/// 前置摄像头实时预览（只预览不录制，PRD F-10 相机体验的最小实现）。
/// 权限被拒或设备占用时降级为纯黑底 + 提示，绝不阻塞提词功能。
struct CameraPreviewView: View {
    @State private var permissionGranted: Bool?
    @State private var session = AVCaptureSession()

    var body: some View {
        Group {
            switch permissionGranted {
            case true:
                CameraLayerView(session: session)
            case false:
                VStack(spacing: 8) {
                    Image(systemName: "video.slash").font(.title)
                    Text("相机不可用（可在设置中开启权限）")
                        .font(.caption)
                }
                .foregroundStyle(.secondary)
            case nil:
                Color.black
            default:
                Color.black
            }
        }
        .onAppear { checkPermission() }
    }

    private func checkPermission() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            permissionGranted = true
            startSession()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                Task { @MainActor in
                    permissionGranted = granted
                    if granted { startSession() }
                }
            }
        default:
            permissionGranted = false
        }
    }

    private func startSession() {
        guard !session.isRunning else { return }
        session.beginConfiguration()
        session.sessionPreset = .high
        if let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front),
           let input = try? AVCaptureDeviceInput(device: device),
           session.canAddInput(input) {
            session.addInput(input)
        } else {
            session.commitConfiguration()
            permissionGranted = false
            return
        }
        session.commitConfiguration()
        // 会话启动放后台队列（主线程启动会卡 UI 一瞬）；
        // AVCaptureSession 自身线程安全（Apple 文档），用 nonisolated(unsafe) 跨界传递
        nonisolated(unsafe) let s = session
        Task.detached {
            s.startRunning()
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
