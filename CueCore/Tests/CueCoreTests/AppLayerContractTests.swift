import XCTest
@testable import CueCore

/// TDD 红绿灯：App 层源码契约测试。
/// 用户真机实测失败项固化于此；先红 → 修 App 层 → 转绿。
/// 路径相对 CueCore 目录（swift test 的 cwd 为 Package.swift 所在目录）。
final class AppLayerContractTests: XCTestCase {

    private func appSource(_ relative: String) -> String {
        let url = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .deletingLastPathComponent()   // CueCore -> 项目根
            .appendingPathComponent(relative)
        return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    // MARK: - P0 跟读链路

    /// TDD-A1：音量节流时间戳不得是 static 且与局部快照混用（否则音量条固定不动）
    func testA1_MicLevelThrottleIsNotStaticShared() {
        let src = appSource("CueLine/Voice/SpeechBackend.swift")
        XCTAssertFalse(src.contains("static var lastLevelSentAt"),
                       "lastLevelSentAt 不应是 static 共享状态（两条引擎路径互相干扰）")
        XCTAssertFalse(src.contains("let lastSent = Self.lastLevelSentAt"),
                       "tap 回调不应快照启动时的旧时间戳")
    }

    /// TDD-A2：语音启动必须等音频链路真正就绪，且严禁使用全文对齐 consumeFull
    func testA2_AnalyzerStartReportsRealReadiness() {
        let src = appSource("CueLine/Voice/SpeechBackend.swift")
        let vm = appSource("CueLine/Prompter/PrompterViewModel.swift")
        XCTAssertTrue(src.contains("onReady") || src.contains("async -> Bool"),
                      "SpeechBackend.start 必须提供就绪信号或改 async")
        XCTAssertTrue(vm.contains("正在准备"),
                      "启动期 UI 必须显示准备中状态，不能假显示已开启")
        XCTAssertFalse(vm.contains("consumeFull"),
                       "严禁使用全文对齐 consumeFull（会把常见词弹到稿子中后段并卡死）")
        XCTAssertTrue(vm.contains("FollowMatcher.follow"),
                      "必须走极简 FollowMatcher 对齐（替换复杂 consume()）")
    }

    /// TDD-A3：模型下载进度不得再除以 totalUnitCount
    func testA3_ModelDownloadProgressIsNotDividedByBytes() {
        let src = appSource("CueLine/Voice/SpeechBackend.swift")
        XCTAssertFalse(src.contains("fractionCompleted) / total"),
                       "fractionCompleted 已是 0~1，不能再除以 totalUnitCount")
    }

    // MARK: - P0 手动调行 / 工具按钮

    /// TDD-A4：文字区必须挂 DragGesture 并接到 vm 的 drag 方法（用户实测：不能手动上下调）
    func testA4_TextAreaHasDragGestureWiredToViewModel() {
        let view = appSource("CueLine/Prompter/PrompterView.swift")
        let vm = appSource("CueLine/Prompter/PrompterViewModel.swift")
        XCTAssertTrue(view.contains("dragStartedIfNeeded") || view.contains("dragChanged"),
                      "PrompterView 文字区必须调用 vm.dragStartedIfNeeded / dragChanged / dragFinishedIfNeeded")
        XCTAssertTrue(view.contains("DragGesture"), "文字区必须存在 DragGesture")
        XCTAssertFalse(vm.contains("/// DragGesture.onChanged 首次触发时记录基准") &&
                       !view.contains("dragChanged"), "drag 方法不得成为死代码")
    }

    /// TDD-A5：工具胶囊每个按钮必须真正触发引擎动作（用户实测：只有字号加减有用）
    func testA5_ControlPillButtonsAllHaveRealActions() {
        let view = appSource("CueLine/Prompter/PrompterView.swift")
        XCTAssertTrue(view.contains("jumpToParagraph(0)") || view.contains("jumpToTop"),
                      "一键置顶必须调用跳到开头的方法")
        XCTAssertTrue(view.contains("jumpToEnd()"),
                      "一键到尾必须调用 jumpToEnd()")
        XCTAssertTrue(view.contains("reset()"), "一键重置必须调用 vm.reset()")
        XCTAssertTrue(view.contains("contentShape"), "按钮需 contentShape 保证 hit-testing 可靠")
    }

    /// TDD-A6：当前行位置口径必须统一（三处不得各算各的）
    func testA6_ReadLineOffsetIsUnified() {
        let vm = appSource("CueLine/Prompter/PrompterViewModel.swift")
        XCTAssertTrue(vm.contains("readLineOffset"),
                      "应提供统一 readLineOffset 函数")
        // 跟读相关三个函数（targetOffset / syncCursorFromOffset / dragEnded）必须复用 readLineOffset()
        let start = vm.range(of: "func targetOffset()")!.lowerBound
        let end = vm.range(of: "func jumpToParagraph")!.lowerBound
        let followCode = String(vm[start..<end])
        XCTAssertFalse(followCode.contains("panelSize.height / 2"),
                       "跟读相关函数不得各自手写 panelSize.height / 2，必须复用 readLineOffset()")
    }

    /// TDD-A7：真机麦克风 tap 失败必须可见（当前 engine.start() 失败被静默吞掉）
    func testA7_MicTapFailureIsObservable() {
        let src = appSource("CueLine/Voice/SpeechBackend.swift")
        XCTAssertTrue(src.contains("engine.start()") && src.contains("print(\"[CueLine]"),
                      "麦克风 tap / engine.start 失败必须打印可诊断日志")
        XCTAssertTrue(src.contains("tap 已就绪") || src.contains("麦克风 tap 启动"),
                      "麦克风 tap 成功时必须有可核验日志（区分回灌与真机）")
    }

    /// TDD-A8：音频会话必须用 .videoRecording（.measurement 会关闭语音处理导致识别零产出）
    func testA8_AudioSessionUsesVideoRecordingMode() {
        let src = appSource("CueLine/Voice/SpeechBackend.swift")
        XCTAssertTrue(src.contains("mode: .videoRecording"),
                      "必须使用 .videoRecording 保留 iOS 语音增强，否则 SFSpeechRecognizer 收不到声音")
        XCTAssertFalse(src.contains("mode: .measurement"),
                       "严禁使用 .measurement（关闭 AGC/语音处理，识别零产出）")
        XCTAssertFalse(src.contains("automaticallyConfiguresApplicationAudioSession = true"),
                       "相机不得覆盖共享音频会话")
    }

    /// TDD-A9：跟读固定常驻，错误与结束自动重连，只有用户手动关闭才停止
    func testA9_VoiceFollowIsSticky() {
        let vm = appSource("CueLine/Prompter/PrompterViewModel.swift")
        XCTAssertTrue(vm.contains("userWantsVoice"), "必须有用户意图标志区分手动关闭与异常中断")
        XCTAssertTrue(vm.contains("handleFinalRestart"), "识别自然结束必须自动重连")
        XCTAssertFalse(vm.contains("statusMessage = msg.contains(\"1110\")") && vm.contains("stopVoice()\n        statusMessage"),
                       "错误时不得 stopVoice 直接停掉跟读")
    }
}
