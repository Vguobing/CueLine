import SwiftUI
import AVFoundation

/// 美颜预览视图（V0.0.049）：`AVSampleBufferDisplayLayer` 显示 BeautyCaptureEngine 输出的滤镜后帧。
/// 预览与录制写盘是同一块 CVPixelBuffer（所见即所得，无第二次滤镜）。
/// 前置镜像：只翻转显示层几何（scaleX = -1），不动像素——录制 / 拍照拿到的仍是正向非镜像画面。
struct BeautyPreviewView: UIViewRepresentable {
    final class PreviewUIView: UIView {
        override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }
        var displayLayer: AVSampleBufferDisplayLayer { layer as! AVSampleBufferDisplayLayer }
    }

    func makeUIView(context: Context) -> PreviewUIView {
        let view = PreviewUIView()
        view.backgroundColor = .black
        view.displayLayer.videoGravity = .resizeAspectFill
        view.displayLayer.backgroundColor = UIColor.black.cgColor
        // 前置镜像：和照镜子一样自然（同旧 AVCaptureVideoPreviewLayer.isVideoMirrored = true）
        view.displayLayer.setAffineTransform(CGAffineTransform(scaleX: -1, y: 1))
        CameraManager.shared.attachPreview(view.displayLayer)
        return view
    }

    func updateUIView(_ uiView: PreviewUIView, context: Context) {}

    static func dismantleUIView(_ uiView: PreviewUIView, coordinator: ()) {
        CameraManager.shared.attachPreview(nil)
    }
}
