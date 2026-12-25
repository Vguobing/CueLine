import XCTest
@testable import CueCore

/// Phase 4 清理后，FollowEngine 仍在用的控制/诊断接口行为测试：
/// setCursor / takeover / reset / diagnostics / params。
/// （旧的 consume/consumeFull 旧 DP 对齐测试已随实现删除。）
final class FollowEngineControlTests: XCTestCase {

    private let script = "大家好，欢迎来到今天的节目。今天我们要聊一个非常有意思的话题。"

    // MARK: - setCursor

    /// setCursor 正常推进：cursor 更新、状态转「跟随中」、事件记录为「推进」
    func testSetCursorAdvancesCursorAndState() {
        let engine = FollowEngine(script: script)
        XCTAssertEqual(engine.cursor, 0)
        XCTAssertEqual(engine.state, .waiting)

        engine.setCursor(5)
        XCTAssertEqual(engine.cursor, 5)
        XCTAssertEqual(engine.state, .following)

        let d = engine.diagnostics()
        XCTAssertEqual(d.cursor, 5)
        XCTAssertEqual(d.state, .following)
        XCTAssertEqual(d.events.last?.kind, .advance)
        XCTAssertEqual(d.events.last?.from, 0)
        XCTAssertEqual(d.events.last?.to, 5)
    }

    /// setCursor 边界夹取：负数夹到 0；超过 token 数夹到末尾并进入「已读完」；再设回合法位置恢复「跟随中」
    func testSetCursorClampsToValidTokenRange() {
        let engine = FollowEngine(script: script)
        let n = engine.script.tokens.count
        XCTAssertGreaterThan(n, 0)

        engine.setCursor(-100)
        XCTAssertEqual(engine.cursor, 0)

        engine.setCursor(n + 999)
        XCTAssertEqual(engine.cursor, n)
        XCTAssertEqual(engine.state, .finished)
        XCTAssertEqual(engine.diagnostics().state, .finished)

        engine.setCursor(3)
        XCTAssertEqual(engine.cursor, 3)
        XCTAssertEqual(engine.state, .following)
        XCTAssertEqual(engine.diagnostics().cursor, 3)
    }

    // MARK: - takeover

    /// takeover 夹取并更新状态：中间位置→跟随中，越界→末尾「已读完」/开头，事件为「手动接管」
    func testTakeoverClampsAndUpdatesState() {
        let engine = FollowEngine(script: script)
        let n = engine.script.tokens.count

        engine.takeover(cursor: 7, currentCumulative: "")
        XCTAssertEqual(engine.cursor, 7)
        XCTAssertEqual(engine.state, .following)
        XCTAssertEqual(engine.diagnostics().events.last?.kind, .manual)
        XCTAssertEqual(engine.diagnostics().events.last?.from, 0)
        XCTAssertEqual(engine.diagnostics().events.last?.to, 7)

        engine.takeover(cursor: n + 50, currentCumulative: "")
        XCTAssertEqual(engine.cursor, n)
        XCTAssertEqual(engine.state, .finished)

        engine.takeover(cursor: -5, currentCumulative: "")
        XCTAssertEqual(engine.cursor, 0)
        XCTAssertEqual(engine.state, .following)
        XCTAssertEqual(engine.diagnostics().events.last?.kind, .manual)
        XCTAssertEqual(engine.diagnostics().events.last?.from, n)
        XCTAssertEqual(engine.diagnostics().events.last?.to, 0)
    }

    // MARK: - reset

    /// reset 归零：任意位置调用后 cursor=0、state=waiting，并记录「重置」事件
    func testResetReturnsToStartAndWaiting() {
        let engine = FollowEngine(script: script)
        engine.setCursor(10)
        XCTAssertEqual(engine.state, .following)

        engine.reset()
        XCTAssertEqual(engine.cursor, 0)
        XCTAssertEqual(engine.state, .waiting)
        let d = engine.diagnostics()
        XCTAssertEqual(d.cursor, 0)
        XCTAssertEqual(d.state, .waiting)
        XCTAssertEqual(d.events.last?.kind, .reset)
        XCTAssertEqual(d.events.last?.from, 0)
        XCTAssertEqual(d.events.last?.to, 0)
    }

    // MARK: - diagnostics

    /// diagnostics 快照与引擎状态一致：cursor / state / scriptTokenCount 同步，初态无事件
    func testDiagnosticsSnapshotMatchesEngineState() {
        let engine = FollowEngine(script: script)
        let n = engine.script.tokens.count
        XCTAssertEqual(n, ScriptIndex(rawText: script).tokens.count)
        XCTAssertEqual(n, FollowMatcher.keys(script).count)

        let d0 = engine.diagnostics(now: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(d0.cursor, 0)
        XCTAssertEqual(d0.state, .waiting)
        XCTAssertEqual(d0.scriptTokenCount, n)
        XCTAssertTrue(d0.events.isEmpty)
        XCTAssertTrue(d0.silent, "无语音输入时 silent 为 true")
        XCTAssertEqual(d0.lagMs, 0)

        engine.setCursor(4)
        let d1 = engine.diagnostics(now: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(d1.cursor, engine.cursor)
        XCTAssertEqual(d1.state, engine.state)
        XCTAssertEqual(d1.cursor, 4)
        XCTAssertEqual(d1.events.count, 1)
    }

    /// 事件上限：内部最多留 200 条，诊断快照只返回最近 50 条
    func testDiagnosticsEventsAreCappedToMostRecent() {
        let engine = FollowEngine(script: script)
        for i in 0..<250 {
            engine.setCursor(i % 9)
        }
        let d = engine.diagnostics()
        XCTAssertEqual(d.events.count, 50, "诊断快照只返回最近 50 条事件")
        XCTAssertEqual(d.events.first?.to, 200 % 9)
        XCTAssertEqual(d.events.last?.to, 249 % 9)
        XCTAssertEqual(d.cursor, 249 % 9)
    }

    // MARK: - params

    /// init(script:params:) 与 params 读写保持原样：预设原样保存，可中途替换
    func testParamsPresetIsStoredAndReplaceable() {
        let engine = FollowEngine(script: script, params: .strict)
        XCTAssertEqual(engine.params.advanceMinAvgScore, TuningParams.strict.advanceMinAvgScore)

        engine.params = TuningParams.preset(named: "紧贴")
        XCTAssertEqual(engine.params.advanceMinAvgScore, TuningParams.tight.advanceMinAvgScore)

        // 改参数后控制接口仍正常工作
        engine.setCursor(2)
        XCTAssertEqual(engine.cursor, 2)
        XCTAssertEqual(engine.diagnostics().cursor, 2)
    }
}
