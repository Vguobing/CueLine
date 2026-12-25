import Foundation
import SwiftData

#if DEBUG
/// 端到端自动验证通道（仅 DEBUG）：
/// 启动参数 -voiceTestAuto → 自动创建/选中「自动验证稿」并自动开启语音跟读；
/// 启动参数 -voiceFeedFile → 用内置 TTS 音频替代麦克风（保持生产引擎路径不变）。
/// 用途：装机自动跑，日志断言「游标推进 + 滚动推进」，不通过不交付。
@MainActor
enum VoiceTestHarness {
    static let scriptTitle = "自动验证稿"
    static let scriptContent = "大家好，欢迎来到自动验证环节。今天我们测试智能语音跟读功能。第一条要点，文字必须跟着声音滚动。第二条要点，加词的时候要停下来等待。第三条要点，跳读之后要自己找回位置。如果这三条都能做到，说明整条链路已经打通，可以交给用户实测。感谢观看，验证结束。"

    static var isActive: Bool {
        ProcessInfo.processInfo.arguments.contains("-voiceTestAuto")
    }

    /// UI 测试模式：跳过相机预览与权限请求（模拟器无摄像头，权限弹窗会堵死 UI 自动化）
    static var isUITestMode: Bool {
        ProcessInfo.processInfo.arguments.contains("-uiTestMode")
    }

    /// 启动参数 -fontSize N：验证排版用（如 -fontSize 44 测大字溢出）
    static var preferredFontSize: CGFloat? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-fontSize"), i + 1 < args.count,
              let v = Double(args[i + 1]) else { return nil }
        return CGFloat(v)
    }

    /// 启动参数 -voiceTestRecord：自动录制 12 秒后停止（验证录制与音轨）
    static var isRecordTest: Bool {
        ProcessInfo.processInfo.arguments.contains("-voiceTestRecord")
    }

    /// 自动开跟读只允许一次（多个视图实例的 onAppear 都会触发，必须去重）
    private static var voiceAutoStarted = false
    /// 自动录制也只允许一次（提词台模式来回切换会再次触发 onAppear）
    private static var recordAutoStarted = false

    static func autoStartIfNeeded(_ vm: PrompterViewModel) {
        guard isActive, !voiceAutoStarted, !vm.isEngineActive else { return }
        voiceAutoStarted = true
        vm.startVoice()
    }

    static func autoRecordIfNeeded(_ camera: CameraManager, vm: PrompterViewModel? = nil) {
        guard isRecordTest, !recordAutoStarted else { return }
        // 只在验证会话里触发一次
        guard ProcessInfo.processInfo.arguments.contains("-voiceTestAuto") else { return }
        recordAutoStarted = true
        Task {
            try? await Task.sleep(for: .seconds(3))
            let cursorAtStart = vm?.engine.cursor ?? -1
            print("[CueLine-VERIFY] 自动录制开始（游标起点 \(cursorAtStart)）")
            camera.startRecording()
            try? await Task.sleep(for: .seconds(12))
            let cursorAtEnd = vm?.engine.cursor ?? -1
            camera.stopRecording()
            // 共存断言：录制期间游标推进 ≥1 = 录制与识别共享麦克风 OK
            let coexistOK = cursorAtEnd > cursorAtStart
            print("[CueLine-VERIFY] 共存断言: 游标 \(cursorAtStart)→\(cursorAtEnd) \(coexistOK ? "✅ 录制与识别共存 OK" : "❌ 录制期间游标停住（排查 AudioSessionCoordinator / 相机会话抢麦克风）")")
        }
    }

    /// 内置 TTS 音频（与 scriptContent 一字不差）
    static var audioFileURL: URL? {
        guard ProcessInfo.processInfo.arguments.contains("-voiceFeedFile") else { return nil }
        return Bundle.main.url(forResource: "testread", withExtension: "aiff")
    }

    /// 找不到「自动验证稿」就创建，并把它设为当前提词稿件
    static func prepare() {
        guard isActive else { return }
        let defaults = UserDefaults.standard
        // 直接用 SwiftData 上下文不方便在此取；交给 RootView 完成（见 CueLineApp）
        _ = defaults
    }

    static func prepareAndSelect(_ context: ModelContext) {
        guard isActive else { return }
        let descriptor = FetchDescriptor<ScriptItem>(predicate: #Predicate { $0.title == scriptTitle })
        let item: ScriptItem
        if let found = try? context.fetch(descriptor).first {
            item = found
            item.content = scriptContent // 内容与音频保持一致
            item.updatedAt = Date()
        } else {
            item = ScriptItem(title: scriptTitle, content: scriptContent)
            context.insert(item)
        }
        UserDefaults.standard.set(item.id.uuidString, forKey: "lastScriptID")
        print("[CueLine-VERIFY] 验证稿已就绪 id=\(item.id.uuidString)")
    }
}
#endif
