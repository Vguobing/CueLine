import XCTest
@testable import CueCore

/// TDD 契约测试：把用户真机实测的失败场景固化成红灯，修完 App 层后再逐条转绿。
/// 覆盖：跟读推进 → 滚动目标必然变化；穿插等待；按钮/手势对应的引擎动作可用。
final class TDDContractTests: XCTestCase {

    private let script = """
    大家好，欢迎来到今天的节目。
    今天我们要聊一个非常有意思的话题，人工智能正在改变我们的生活。
    这个方法很好，很多人都在用。
    另外我还想补充一点，这个方法很好，值得我们认真对待。
    感谢收看，我们下期再见。
    """

    /// 给定脚本行数与行高，模拟 PrompterViewModel.targetOffset 的公式
    private func targetOffset(cursor: Int, totalTokens: Int, lineCount: Int,
                              lineHeight: CGFloat, panelHeight: CGFloat) -> CGFloat {
        let tokenIdx = max(0, min(cursor - 1, totalTokens - 1))
        let line = cursor > 0 ? min(tokenIdx / 12, lineCount - 1) : 0
        return max(0, CGFloat(line) * lineHeight + lineHeight / 2 - panelHeight / 2)
    }

    /// TDD-1：跟读必须让「滚动目标」随朗读单调推进（用户实测：文字压根没动）
    func testTDD1_VoiceFollowAdvancesScrollTarget() {
        let engine = FollowEngine(script: script, params: .balanced)
        let idx = ScriptIndex(rawText: script)
        let firstTarget = targetOffset(cursor: engine.cursor, totalTokens: idx.tokens.count,
                                       lineCount: 8, lineHeight: 45, panelHeight: 280)

        let chars = Array(script)
        var cumulative = ""
        var t = 0.0
        for i in stride(from: 0, to: chars.count, by: 2) {
            cumulative += String(chars[i..<min(i + 2, chars.count)])
            t += 0.3
            engine.consumeFull(cumulative: cumulative, at: Date(timeIntervalSinceReferenceDate: t))
        }

        let lastTarget = targetOffset(cursor: engine.cursor, totalTokens: idx.tokens.count,
                                      lineCount: 8, lineHeight: 45, panelHeight: 280)
        XCTAssertGreaterThan(engine.cursor, 20, "朗读全文后游标必须显著推进")
        XCTAssertGreaterThan(lastTarget, firstTarget, "游标推进必须带动滚动目标变化（文字要动）")
    }

    /// TDD-2：用户实测「穿插字句、语速变化」时不得卡死在开头
    func testTDD2_ImprovPhraseThenResumeStillAdvances() {
        let engine = FollowEngine(script: script, params: .balanced)
        let chunks = ["大家好，", "嗯，这个，", "欢迎来到今天的节目。", "今天我们要聊一个非常有意思的话题"]
        var cumulative = ""
        var t = 0.0
        for chunk in chunks {
            cumulative += chunk
            t += 0.5
            engine.consumeFull(cumulative: cumulative, at: Date(timeIntervalSinceReferenceDate: t))
        }
        XCTAssertGreaterThan(engine.cursor, 12, "穿插即兴字句后必须能继续跟上正文")
    }

    /// TDD-3：工具按钮「一键置顶 / 一键到尾 / 重置」对应的引擎状态必须可观测
    func testTDD3_ManualJumpAndResetAreEffective() {
        let engine = FollowEngine(script: script, params: .balanced)
        let idx = ScriptIndex(rawText: script)
        XCTAssertGreaterThan(idx.tokens.count, 50)

        engine.takeover(cursor: idx.tokens.count, currentCumulative: "")
        XCTAssertEqual(engine.cursor, idx.tokens.count, "一键到尾必须把游标置到末尾")
        XCTAssertEqual(engine.state, .finished)

        engine.takeover(cursor: 0, currentCumulative: "")
        XCTAssertEqual(engine.cursor, 0, "一键置顶必须把游标置到开头")

        engine.reset()
        XCTAssertEqual(engine.cursor, 0, "重置必须把游标归零")
        XCTAssertEqual(engine.state, .waiting)
    }

    /// TDD-4：滚动控制器在目标变化时，每帧 tick 必须产生位移
    func testTDD4_ScrollerMovesOnTargetChange() {
        let scroller = ScrollController()
        var now = Date(timeIntervalSinceReferenceDate: 100)
        for _ in 0..<30 {
            now = now.addingTimeInterval(1.0 / 60.0)
            scroller.voiceTrackingTick(target: 200, dt: 1.0 / 60.0, maxOffset: 1000,
                                       featherFraction: 0.13, maxVelocity: 260, minVelocity: 40)
        }
        XCTAssertGreaterThan(scroller.offset, 5, "目标变化时滚动控制器必须推动 offset")
    }
}
