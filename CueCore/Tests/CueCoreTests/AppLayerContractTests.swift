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

    /// TDD-A4：文字区必须是原生 UIScrollView 画布并接到 vm（Phase 1 丝滑引擎：原生跟手/惯性 + 滚动结束回调）
    func testA4_TextAreaHasDragGestureWiredToViewModel() {
        let view = appSource("CueLine/Prompter/PrompterView.swift")
        let vm = appSource("CueLine/Prompter/PrompterViewModel.swift")
        let canvas = appSource("CueLine/Prompter/PrompterCanvasView.swift")
        XCTAssertTrue(canvas.contains("UIScrollView"), "文字区必须是原生 UIScrollView 画布（丝滑引擎）")
        XCTAssertTrue(view.contains("PrompterCanvasRepresentable"), "PrompterView 必须挂 UIKit 画布")
        XCTAssertTrue(vm.contains("attachCanvas") && vm.contains("userScrollSettled"),
                      "画布回调必须接到 VM（滚动停稳 → 游标接管 + 平滑吸附）")
        XCTAssertTrue(canvas.contains("scrollViewDidEndDecelerating"), "惯性滑行结束必须有回调")
        XCTAssertTrue(view.contains("DragGesture"), "浮窗把手的拖动仍用 DragGesture")
    }

    /// TDD-A5：工具胶囊每个按钮必须真正触发引擎动作（用户实测：只有字号加减有用）
    /// Phase 2：QCam 8 键工具条不再保留独立「重置」键——回到开头由 jumpUp（vm.jumpToTop）承担。
    func testA5_ControlPillButtonsAllHaveRealActions() {
        let view = appSource("CueLine/Prompter/PrompterView.swift")
        XCTAssertTrue(view.contains("jumpToParagraph(0)") || view.contains("jumpToTop"),
                      "一键置顶必须调用跳到开头的方法")
        XCTAssertTrue(view.contains("jumpToEnd()"),
                      "一键到尾必须调用 jumpToEnd()")
        XCTAssertTrue(view.contains("vm.jumpToTop()") && view.contains("vm.jumpToEnd()"),
                      "8 键工具条：jumpUp 承担原重置键语义（跳到开头），jumpDown 跳到结尾，必须接真实动作")
        XCTAssertTrue(view.contains("contentShape"), "按钮需 contentShape 保证 hit-testing 可靠")
    }

    /// TDD-A6：当前行位置口径必须统一（三处不得各算各的）
    func testA6_ReadLineOffsetIsUnified() {
        let vm = appSource("CueLine/Prompter/PrompterViewModel.swift")
        XCTAssertTrue(vm.contains("readLineOffset"),
                      "应提供统一 readLineOffset 函数")
        // 跟读相关三个函数（targetOffset / syncCursorFromOffset / dragEnded）必须复用 readLineOffset()
        let start = vm.range(of: "func targetOffset()")!.lowerBound
        let end = vm.range(of: "func continuousTargetOffset")!.lowerBound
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

    // MARK: - Phase 3 跟读正确性（P0）

    /// 去掉整行注释，只看可执行代码（避免注释里提到旧实现造成误判）
    private func codeWithoutComments(_ src: String) -> String {
        src.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
    }

    /// TDD-A10：识别出错 / 自然结束自动重连不得把游标与画布拉回开头（只重置识别会话侧状态）
    func testA10_ReconnectPreservesCursorAndCanvas() {
        let vm = appSource("CueLine/Prompter/PrompterViewModel.swift")
        guard let errorStart = vm.range(of: "private func handleError"),
              let finalStart = vm.range(of: "private func handleFinalRestart"),
              let cumulativeStart = vm.range(of: "private func handleCumulative") else {
            XCTFail("PrompterViewModel 缺少 handleError / handleFinalRestart / handleCumulative")
            return
        }
        let errorBody = codeWithoutComments(String(vm[errorStart.lowerBound..<finalStart.lowerBound]))
        let finalBody = codeWithoutComments(String(vm[finalStart.lowerBound..<cumulativeStart.lowerBound]))
        for (name, body) in [("handleError", errorBody), ("handleFinalRestart", finalBody)] {
            XCTAssertTrue(body.contains("userWantsVoice"),
                          "\(name)：自动重连仅限用户仍想跟读时进行（只有用户手动关闭才停）")
            XCTAssertFalse(body.contains("engine.reset()"),
                           "\(name)：重连不得 engine.reset() 把读到的游标拉回开头")
            XCTAssertFalse(body.contains("scroller.reset()"),
                           "\(name)：重连不得 scroller.reset() 把画布滚动位置拉回开头")
            XCTAssertTrue(body.contains("lastCumulative = \"\""),
                          "\(name)：重连必须清空识别会话的累积转写（新会话从空累积串开始）")
            XCTAssertTrue(body.contains("startBackend()"),
                          "\(name)：重连必须自动重启识别后端")
            XCTAssertTrue(body.contains("!self.isEngineActive"),
                          "\(name)：重连任务需防重复启动（防止并发重连）")
        }
    }

    /// TDD-A11：回到开头 / 末尾（含重置）的保持期必须与工作手册口径一致：8 秒
    func testA11_JumpHoldPeriodIsEightSeconds() {
        let vm = appSource("CueLine/Prompter/PrompterViewModel.swift")
        XCTAssertFalse(vm.contains("addingTimeInterval(3)"),
                       "回到开头/末尾的保持期不得再是 3 秒（工作手册口径 8 秒）")
        XCTAssertTrue(vm.contains("jumpHoldInterval: TimeInterval = 8"),
                      "保持期应提取为 8 秒常量 jumpHoldInterval，与 FollowEngine 手动接管口径一致")
        guard let topStart = vm.range(of: "func jumpToTop()"),
              let endStart = vm.range(of: "func jumpToEnd()"),
              let resetStart = vm.range(of: "func reset()") else {
            XCTFail("PrompterViewModel 缺少 jumpToTop / jumpToEnd / reset")
            return
        }
        let topBody = String(vm[topStart.lowerBound..<endStart.lowerBound])
        let endBody = String(vm[endStart.lowerBound..<resetStart.lowerBound])
        XCTAssertTrue(topBody.contains("holdUntil = Date().addingTimeInterval(Self.jumpHoldInterval)"),
                      "jumpToTop（含 reset）必须设置 8 秒保持期")
        XCTAssertTrue(endBody.contains("holdUntil = Date().addingTimeInterval(Self.jumpHoldInterval)"),
                      "jumpToEnd 必须设置 8 秒保持期")
    }

    /// TDD-A12：跟读稿件键必须取 token 级（与 ScriptIndex.tokens 一一对应），不得再按字符逐个生成
    func testA12_ScriptKeysUseTokenDomain() {
        let vm = appSource("CueLine/Prompter/PrompterViewModel.swift")
        XCTAssertFalse(vm.contains("FollowMatcher.keys(script.content)"),
                       "稿件键不得再对脚本原文按字符数键（英文单词/数字会与 token 游标错位）")
        XCTAssertTrue(vm.contains("scriptKeys = index.tokenKeys"),
                      "稿件键必须取自 ScriptIndex.tokenKeys（token 下标域，与 tokens 一一对应）")
        XCTAssertTrue(vm.contains("FollowMatcher.keys(text)"),
                      "识别侧仍用 FollowMatcher.keys(累积转写) 生成同口径 token 级键")
    }
}
