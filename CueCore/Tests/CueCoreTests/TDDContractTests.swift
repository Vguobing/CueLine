import XCTest
@testable import CueCore

/// TDD 契约测试：把用户真机实测的失败场景固化成红灯，修完 App 层后再逐条转绿。
/// 覆盖：按钮/手势对应的引擎动作可用。
///
/// Phase 4 清理：依赖已删除的 FollowEngine.consume/consumeFull 与 ScrollController 的
/// TDD-1/2/4/5/6/7/8 已移除；保留只依赖仍在用 API（takeover/reset）的 TDD-3。
final class TDDContractTests: XCTestCase {

    private let script = """
    大家好，欢迎来到今天的节目。
    今天我们要聊一个非常有意思的话题，人工智能正在改变我们的生活。
    这个方法很好，很多人都在用。
    另外我还想补充一点，这个方法很好，值得我们认真对待。
    感谢收看，我们下期再见。
    """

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
}
