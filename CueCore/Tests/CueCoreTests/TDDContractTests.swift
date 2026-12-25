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

    private func tokenIndex(of word: String, in index: ScriptIndex) -> Int {
        let joined = index.tokens.map { $0.raw }.joined()
        guard let range = joined.range(of: word) else { return index.tokens.count }
        return joined.distance(from: joined.startIndex, to: range.lowerBound)
    }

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

    /// TDD-5（核心回归）：逐字念稿，游标必须逐字推进，禁止一次跳到中后段
    /// 复现用户实测：念「大家好，欢迎来到自动验证环节」时 consumeFull 把游标弹到 76/108
    func testTDD5_IncrementalFollowNeverJumpsAhead() {
        let engine = FollowEngine(script: script, params: .balanced)
        let prefix = "大家好，欢迎来到今天的节目。"
        let chars = Array(prefix)
        var cumulative = ""
        var t = 0.0
        var prev = 0
        for i in 0..<chars.count {
            cumulative += String(chars[i])
            t += 0.18
            engine.consume(cumulative: cumulative, at: Date(timeIntervalSinceReferenceDate: t))
            // 每次增量推进不得超过 5 个 token（绝不全文跳）
            XCTAssertLessThanOrEqual(engine.cursor - prev, 5,
                                     "读到「\(cumulative)」时游标从 \(prev) 跳到 \(engine.cursor)，发生全文跳读")
            prev = engine.cursor
        }
        XCTAssertGreaterThan(engine.cursor, 8, "读完第一句后游标应推进到句末附近")
    }

    /// TDD-6：穿插即兴字句时游标原地等待，不跳不抢跑（SFSpeechRecognizer 累积追加语义）
    func testTDD6_ImprovHoldsCursorThenResumes() {
        let engine = FollowEngine(script: script, params: .balanced)
        // 先读到第一句开头
        var cumulative = ""
        var t = 0.0
        for ch in Array("大家好，欢迎") {
            cumulative.append(ch)
            t += 0.18
            engine.consume(cumulative: cumulative, at: Date(timeIntervalSinceReferenceDate: t))
        }
        let cursorBeforeImprov = engine.cursor
        XCTAssertGreaterThan(cursorBeforeImprov, 0)

        // 即兴加字：累积串继续追加（SF 真实语义，不替换尾部）
        let improv = "嗯这个那个啊"
        for ch in Array(improv) {
            cumulative.append(ch)
            t += 0.3
            engine.consume(cumulative: cumulative, at: Date(timeIntervalSinceReferenceDate: t))
            XCTAssertEqual(engine.cursor, cursorBeforeImprov, "即兴期间（尚未读回原稿）游标必须原地等待")
        }

        // 说回原稿：逐字推进，最终跟到「来到今天的节目」末尾
        for ch in Array("来到今天的节目") {
            cumulative.append(ch)
            t += 0.3
            engine.consume(cumulative: cumulative, at: Date(timeIntervalSinceReferenceDate: t))
        }
        let idx = ScriptIndex(rawText: script)
        let target = tokenIndex(of: "节目", in: idx)
        XCTAssertGreaterThanOrEqual(engine.cursor, target - 3,
                                    "说回原稿后必须跟到当前朗读位置，不能停在即兴前的 \(cursorBeforeImprov)")
        XCTAssertLessThanOrEqual(engine.cursor, target + 3,
                                 "不能越过当前朗读位置跳到更后面")
    }

    /// TDD-7：takeover / reset 后卡死计数器归零（审查报告 P0-1）
    func testTDD7_TakeoverAndResetClearStuckCounter() {
        let engine = FollowEngine(script: script, params: .balanced)
        // 连续喂 6 次无法匹配的噪声，触发 stuckUpdates >= 4
        var t = 0.0
        for i in 1...6 {
            t += 0.4
            engine.consumeFull(cumulative: "完全无关的噪声句子第\(i)遍", at: Date(timeIntervalSinceReferenceDate: t))
        }
        engine.takeover(cursor: 5, currentCumulative: "")
        // 接管后喂一个仅匹配开头一两个字、但远处有独特短语的内容，不应因放宽门槛跳飞
        engine.consumeFull(cumulative: "大家好但是远处有完全无关的东西", at: Date(timeIntervalSinceReferenceDate: t + 0.4))
        XCTAssertLessThanOrEqual(engine.cursor, 12,
                                 "手动接管后单调门槛应恢复严格，不能被残留的 stuckUpdates 放开")
    }

    /// TDD-8：手动跳转后的 8 秒保持期内，重锚定必须被阻止（P0-2 修复验证）
    func testTDD8_ManualJumpHoldBlocksReanchorThenReleases() {
        let engine = FollowEngine(script: script, params: .balanced)
        let idx = ScriptIndex(rawText: script)
        let joined = idx.tokens.map { $0.raw }.joined()
        let endPos = joined.range(of: "感谢收看")!.lowerBound
        let endIndex = joined.distance(from: joined.startIndex, to: endPos)

        let t0 = Date()
        engine.takeover(cursor: 20, currentCumulative: "")
        let held = engine.cursor

        // 保持期内（跳转后 3 秒起读最后一句，远在 8 秒保持期之内）
        var cumulative = ""
        var t = t0.addingTimeInterval(3)
        for ch in Array("感谢收看，我们下期再见") {
            cumulative.append(ch)
            t = t.addingTimeInterval(0.4)
            engine.consume(cumulative: cumulative, at: t)
        }
        XCTAssertEqual(engine.cursor, held, "跳转保持期（8s）内重锚定应被阻止，游标不得被拉到最后一句")

        // 保持期过后：重新跳转后读最后一句，应能重锚定
        engine.takeover(cursor: 20, currentCumulative: "")
        cumulative = ""
        t = t0.addingTimeInterval(20)
        for ch in Array("感谢收看，我们下期再见") {
            cumulative.append(ch)
            t = t.addingTimeInterval(0.4)
            engine.consume(cumulative: cumulative, at: t)
        }
        XCTAssertGreaterThan(engine.cursor, held, "保持期过后应能重锚定到实际朗读位置（最后一句）")
        XCTAssertGreaterThanOrEqual(engine.cursor, endIndex - 3, "重锚定应落到最后一句附近")
    }
}
