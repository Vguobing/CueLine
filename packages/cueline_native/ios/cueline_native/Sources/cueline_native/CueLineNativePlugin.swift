import AVFoundation
import Flutter
import Speech
import UIKit

/// CueLine 原生插件（iOS，M4）：把参照版 App 的 Swift 相机 / 美颜 / 录制 / 拍照 / SFSpeech 语音识别复用给 Flutter。
///
/// 通道约定（Android 侧同名同格式；Dart 见 `packages/cueline_native/lib/cueline_native.dart`）：
/// - MethodChannel `cueline/camera`：ping / getState / configure / stop / resume /
///   startRecording / stopRecording / togglePause / capturePhoto / setBeauty
/// - EventChannel `cueline/camera_events`：{type: state, isRecording, isPaused, statusText} /
///   {type: photoSaved, ok, error}
/// - MethodChannel `cueline/speech`：ping / start {locale, contextualStrings} → started|denied|failed / stop
/// - EventChannel `cueline/speech_events`：{type: ready|cumulative|level|error|final, ...}
/// - MethodChannel `cueline/display`：getBrightness / setBrightness {value}
/// - PlatformView `cueline/camera_preview`：AVSampleBufferDisplayLayer 显示美颜滤镜后的帧（与录制同一块 buffer）
public class CueLineNativePlugin: NSObject, FlutterPlugin {
    private var cameraSink: FlutterEventSink?
    private var speechSink: FlutterEventSink?
    private var speechBackend: SFSpeechBackend?

    public static func register(with registrar: FlutterPluginRegistrar) {
        let instance = CueLineNativePlugin()
        instance.registerChannels(registrar)
    }

    private func registerChannels(_ registrar: FlutterPluginRegistrar) {
        let messenger = registrar.messenger()

        // 注意：register(with:) 里创建的实例没有别的持有者，事件/方法回调必须强引用 self，
        // 否则 register 返回后插件被释放，Dart 侧调用会永远等不到回音（白屏）。

        // 相机 / 录制 / 拍照 / 美颜
        let cameraChannel = FlutterMethodChannel(name: "cueline/camera", binaryMessenger: messenger)
        cameraChannel.setMethodCallHandler { call, result in
            self.handleCamera(call, result: result)
        }
        FlutterEventChannel(name: "cueline/camera_events", binaryMessenger: messenger)
            .setStreamHandler(EventStreamHandler(
                onListen: { sink in
                    self.cameraSink = sink
                    Task { @MainActor in self.emitCameraState() }
                },
                onCancel: { self.cameraSink = nil }))

        // 语音识别（SFSpeechRecognizer 端侧）
        let speechChannel = FlutterMethodChannel(name: "cueline/speech", binaryMessenger: messenger)
        speechChannel.setMethodCallHandler { call, result in
            self.handleSpeech(call, result: result)
        }
        FlutterEventChannel(name: "cueline/speech_events", binaryMessenger: messenger)
            .setStreamHandler(EventStreamHandler(
                onListen: { sink in self.speechSink = sink },
                onCancel: { self.speechSink = nil }))

        // 屏幕亮度（全屏提词台）
        let displayChannel = FlutterMethodChannel(name: "cueline/display", binaryMessenger: messenger)
        displayChannel.setMethodCallHandler { call, result in
            self.handleDisplay(call, result: result)
        }

        // 相机预览平台视图
        registrar.register(CameraPreviewViewFactory(), withId: "cueline/camera_preview")

        // 相机状态回调 → 事件流（主线程）
        Task { @MainActor in
            CameraManager.shared.onStateChange = { [weak self] in self?.emitCameraState() }
            CameraManager.shared.onPhotoResult = { [weak self] ok, msg in
                self?.emitCamera(["type": "photoSaved", "ok": ok, "error": msg ?? NSNull()])
            }
        }
    }

    // MARK: - 事件发送

    private func emitCamera(_ event: [String: Any]) {
        guard let sink = cameraSink else { return }
        if Thread.isMainThread {
            sink(event)
        } else {
            DispatchQueue.main.async { sink(event) }
        }
    }

    @MainActor
    private func emitCameraState() {
        emitCamera(["type": "state", "isRecording": CameraManager.shared.isRecording,
                    "isPaused": CameraManager.shared.isPaused, "statusText": CameraManager.shared.statusText])
    }

    private func emitSpeech(_ event: [String: Any]) {
        guard let sink = speechSink else { return }
        if Thread.isMainThread {
            sink(event)
        } else {
            DispatchQueue.main.async { sink(event) }
        }
    }

    // MARK: - 相机通道

    @MainActor
    private static func cameraSnapshot() -> [String: Any] {
        let m = CameraManager.shared
        return ["isRecording": m.isRecording, "isPaused": m.isPaused, "statusText": m.statusText]
    }

    private func handleCamera(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        switch call.method {
        case "ping":
            result(["platform": "ios", "camera": true, "speech": true])
        case "getState":
            Task { @MainActor in result(Self.cameraSnapshot()) }
        case "configure":
            // 权限 → 配置相机会话并启动预览（幂等；已配置时只补 startRunning）
            Task { @MainActor in
                var granted = false
                switch AVCaptureDevice.authorizationStatus(for: .video) {
                case .authorized:
                    granted = true
                case .notDetermined:
                    granted = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
                        AVCaptureDevice.requestAccess(for: .video) { ok in c.resume(returning: ok) }
                    }
                default:
                    granted = false
                }
                if granted {
                    CameraManager.shared.configureAndStart()
                } else {
                    CameraManager.shared.statusText = "相机不可用（可在设置中开启权限）"
                }
                result(["granted": granted, "state": Self.cameraSnapshot()])
            }
        case "stop":
            Task { @MainActor in
                CameraManager.shared.stopRunning()
                result(Self.cameraSnapshot())
            }
        case "resume":
            Task { @MainActor in
                CameraManager.shared.resumeIfConfigured()
                result(Self.cameraSnapshot())
            }
        case "startRecording":
            Task { @MainActor in
                CameraManager.shared.startRecording()
                result(Self.cameraSnapshot())
            }
        case "stopRecording":
            Task { @MainActor in
                CameraManager.shared.stopRecording()
                result(Self.cameraSnapshot())
            }
        case "togglePause":
            Task { @MainActor in
                CameraManager.shared.togglePause()
                result(Self.cameraSnapshot())
            }
        case "capturePhoto":
            Task { @MainActor in
                CameraManager.shared.capturePhoto()
                result(nil)
            }
        case "setBeauty":
            let args = call.arguments as? [String: Any] ?? [:]
            let settings = BeautySettings(
                enabled: args["enabled"] as? Bool ?? true,
                smooth: args["smooth"] as? Int ?? 30,
                bright: args["bright"] as? Int ?? 15,
                clear: args["clear"] as? Int ?? 20
            )
            Task { @MainActor in
                CameraManager.shared.setBeauty(settings)
                result(nil)
            }
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    // MARK: - 语音通道

    private func handleSpeech(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        switch call.method {
        case "ping":
            result(["platform": "ios", "available": true])
        case "start":
            let args = call.arguments as? [String: Any] ?? [:]
            let localeId = args["locale"] as? String ?? "zh-CN"
            let vocab = args["contextualStrings"] as? [String] ?? []
            Task { @MainActor in
                let granted = await Self.requestSpeechPermissions()
                guard granted else {
                    result("denied")
                    return
                }
                self.speechBackend?.stop()
                let backend = SFSpeechBackend()
                backend.onReady = { [weak self] in
                    UIApplication.shared.isIdleTimerDisabled = true
                    self?.emitSpeech(["type": "ready"])
                }
                let started = backend.start(
                    locale: Locale(identifier: localeId),
                    contextualStrings: vocab,
                    onCumulative: { [weak self] text in
                        self?.emitSpeech(["type": "cumulative", "text": text])
                    },
                    onLevel: { [weak self] peak in
                        self?.emitSpeech(["type": "level", "value": Double(peak)])
                    },
                    onFinal: { [weak self] in
                        UIApplication.shared.isIdleTimerDisabled = false
                        self?.emitSpeech(["type": "final"])
                    },
                    onError: { [weak self] msg in
                        self?.emitSpeech(["type": "error", "message": msg])
                    }
                )
                if started {
                    self.speechBackend = backend
                    result("started")
                } else {
                    backend.stop()
                    result("failed")
                }
            }
        case "stop":
            Task { @MainActor in
                self.speechBackend?.stop()
                self.speechBackend = nil
                UIApplication.shared.isIdleTimerDisabled = false
                result(nil)
            }
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    @MainActor
    private static func requestSpeechPermissions() async -> Bool {
        let mic: Bool
        if #available(iOS 17.0, *) {
            mic = await AVAudioApplication.requestRecordPermission()
        } else {
            mic = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
                AVAudioSession.sharedInstance().requestRecordPermission { c.resume(returning: $0) }
            }
        }
        guard mic else { return false }
        return await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            SFSpeechRecognizer.requestAuthorization { status in
                c.resume(returning: status == .authorized)
            }
        }
    }

    // MARK: - 亮度通道（全屏提词台；退出时由 Dart 侧恢复原亮度）

    @MainActor
    private static var mainScreen: UIScreen? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first?.screen
    }

    private func handleDisplay(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        switch call.method {
        case "getBrightness":
            Task { @MainActor in result(Double(Self.mainScreen?.brightness ?? 0.5)) }
        case "setBrightness":
            let value = (call.arguments as? Double) ?? 0.5
            Task { @MainActor in
                Self.mainScreen?.brightness = CGFloat(min(1.0, max(0.0, value)))
                result(nil)
            }
        default:
            result(FlutterMethodNotImplemented)
        }
    }
}

/// 通用事件流处理器（相机 / 语音共用）
private final class EventStreamHandler: NSObject, FlutterStreamHandler {
    private let onListenCb: (FlutterEventSink?) -> Void
    private let onCancelCb: () -> Void

    init(onListen: @escaping (FlutterEventSink?) -> Void, onCancel: @escaping () -> Void) {
        self.onListenCb = onListen
        self.onCancelCb = onCancel
    }

    func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
        onListenCb(events)
        return nil
    }

    func onCancel(withArguments arguments: Any?) -> FlutterError? {
        onCancelCb()
        return nil
    }
}

// MARK: - 相机预览平台视图（等价参照版 BeautyPreviewView：AVSampleBufferDisplayLayer 显示滤镜后帧）

final class CameraPreviewViewFactory: NSObject, FlutterPlatformViewFactory {
    func create(withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?) -> FlutterPlatformView {
        CameraPreviewPlatformView(frame: frame)
    }

    func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
        FlutterStandardMessageCodec.sharedInstance()
    }
}

final class CameraPreviewPlatformView: NSObject, FlutterPlatformView {
    private let preview: CameraPreviewUIView

    init(frame: CGRect) {
        preview = CameraPreviewUIView(frame: frame)
    }

    func view() -> UIView {
        preview
    }
}

/// 前置镜像只翻转显示层几何（scaleX = -1），不动像素——录制 / 拍照拿到的仍是正向非镜像画面
final class CameraPreviewUIView: UIView {
    override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }
    var displayLayer: AVSampleBufferDisplayLayer { layer as! AVSampleBufferDisplayLayer }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        displayLayer.videoGravity = .resizeAspectFill
        displayLayer.backgroundColor = UIColor.black.cgColor
        displayLayer.setAffineTransform(CGAffineTransform(scaleX: -1, y: 1))
        MainActor.assumeIsolated { CameraManager.shared.attachPreview(displayLayer) }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func removeFromSuperview() {
        super.removeFromSuperview()
        let layerToDetach = displayLayer
        MainActor.assumeIsolated { CameraManager.shared.attachPreview(nil) }
        _ = layerToDetach
    }
}
