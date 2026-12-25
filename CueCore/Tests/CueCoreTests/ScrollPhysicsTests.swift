import XCTest
@testable import CueCore

/// Phase 1 丝滑引擎：滚动物理与连续目标（纯函数）测试。
final class ScrollPhysicsTests: XCTestCase {

    // MARK: - FollowSpring（临界阻尼弹簧）

    /// 收敛、单调、无过冲（临界阻尼的定义性质）
    func testSpringConvergesWithoutOvershoot() {
        var spring = FollowSpring(offset: 0, omega: 20)
        let target: CGFloat = 180
        var last = spring.offset
        for _ in 0..<240 { // 2 秒 @120Hz
            spring.step(to: target, dt: 1.0 / 120.0, maxOffset: 2000)
            XCTAssertLessThanOrEqual(spring.offset, target + 0.01, "临界阻尼不得过冲")
            XCTAssertGreaterThanOrEqual(spring.offset, last - 0.001, "应单调逼近目标")
            last = spring.offset
        }
        XCTAssertEqual(spring.offset, target, accuracy: 0.5, "2 秒内应收敛")
        XCTAssertEqual(spring.velocity, 0, accuracy: 0.5)
        XCTAssertTrue(spring.isSettled(at: target))
    }

    /// 目标突变时位置连续：单帧不会瞬移（这就是「丝滑」的数学保证）
    func testSpringDoesNotTeleportOnTargetJump() {
        var spring = FollowSpring(offset: 0, omega: 20)
        spring.step(to: 300, dt: 1.0 / 120.0, maxOffset: 2000)
        XCTAssertLessThan(spring.offset, 10, "目标从 0 跳到 300，第一帧只能走一点点")
        XCTAssertGreaterThan(spring.offset, 0)
    }

    /// 越界夹取：贴边停住并清零朝外速度
    func testSpringClampsAtBounds() {
        var spring = FollowSpring(offset: 90, omega: 20)
        spring.step(to: 500, dt: 1.0 / 120.0, maxOffset: 100)
        XCTAssertLessThanOrEqual(spring.offset, 100)
        for _ in 0..<200 { spring.step(to: 500, dt: 1.0 / 120.0, maxOffset: 100) }
        XCTAssertEqual(spring.offset, 100, accuracy: 0.001)
        XCTAssertEqual(spring.velocity, 0, accuracy: 0.001)

        var low = FollowSpring(offset: 10, omega: 20)
        for _ in 0..<200 { low.step(to: -80, dt: 1.0 / 120.0, maxOffset: 100) }
        XCTAssertEqual(low.offset, 0, accuracy: 0.001)
    }

    /// 大 dt（后台恢复）也不会数值爆炸
    func testSpringLargeDtIsStable() {
        var spring = FollowSpring(offset: 0, omega: 20)
        spring.step(to: 100, dt: 5.0, maxOffset: 1000)
        XCTAssertGreaterThanOrEqual(spring.offset, 0)
        XCTAssertLessThanOrEqual(spring.offset, 100)
    }

    // MARK: - ScrollTarget（连续目标 / 锚点 / 行反推）

    func testContinuousOffsetInterpolatesWithinLine() {
        let lh: CGFloat = 52
        let anchor: CGFloat = 160
        let maxOff: CGFloat = 10_000
        let start = ScrollTarget.continuousOffset(line: 5, progress: 0, lineHeight: lh, anchorY: anchor, maxOffset: maxOff)
        XCTAssertEqual(start, 5 * lh - anchor, accuracy: 0.001)
        let mid = ScrollTarget.continuousOffset(line: 5, progress: 0.5, lineHeight: lh, anchorY: anchor, maxOffset: maxOff)
        XCTAssertEqual(mid, 5.5 * lh - anchor, accuracy: 0.001)
        let end = ScrollTarget.continuousOffset(line: 5, progress: 1, lineHeight: lh, anchorY: anchor, maxOffset: maxOff)
        let nextLine = ScrollTarget.anchorOffset(line: 6, lineHeight: lh, anchorY: anchor, maxOffset: maxOff)
        XCTAssertEqual(end, nextLine, accuracy: 0.001, "行内进度到 1 时与下一行锚点连续衔接")
        // 行内进度单调
        var prev = start
        for p in stride(from: 0.0, through: 1.0, by: 0.1) {
            let v = ScrollTarget.continuousOffset(line: 5, progress: CGFloat(p), lineHeight: lh, anchorY: anchor, maxOffset: maxOff)
            XCTAssertGreaterThanOrEqual(v, prev)
            prev = v
        }
    }

    func testContinuousOffsetClamps() {
        XCTAssertEqual(ScrollTarget.continuousOffset(line: 0, progress: 0, lineHeight: 52, anchorY: 160, maxOffset: 500), 0)
        XCTAssertEqual(ScrollTarget.continuousOffset(line: 100, progress: 1, lineHeight: 52, anchorY: 160, maxOffset: 300), 300)
        XCTAssertEqual(ScrollTarget.clamp(-5, maxOffset: 100), 0)
        XCTAssertEqual(ScrollTarget.clamp(500, maxOffset: 100), 100)
    }

    func testAnchorLineRoundTrip() {
        let lh: CGFloat = 52
        let anchor: CGFloat = 160
        let maxOff: CGFloat = 10_000
        // 前几行目标为负会被夹到 0（顶部边界），从能被锚定的第一行开始往返验证
        for line in 4..<20 {
            let off = ScrollTarget.anchorOffset(line: line, lineHeight: lh, anchorY: anchor, maxOffset: maxOff)
            let back = ScrollTarget.anchorLine(offset: off, anchorY: anchor, lineHeight: lh, lineCount: 40)
            XCTAssertEqual(back, line, "锚点偏移反推应回到同一行（line=\(line)）")
        }
        // 顶部边界：偏移 0 时锚点位置上的行是 anchorY / lineHeight
        XCTAssertEqual(ScrollTarget.anchorLine(offset: 0, anchorY: anchor, lineHeight: lh, lineCount: 40), 3)
    }

    // MARK: - 审计回归（2026-12-26，docs/审计-Phase1丝滑引擎-20261226.md）

    /// 回归（审计严重-1）：游标落在第 L 行行首时，连续目标的取值
    /// （游标−1 = 第 L−1 行末 token，progress=1.0）必须等于第 L 行的锚点偏移——
    /// 否则手动松手吸附 / 跳转目标会比用户停的位置少一行。
    func testLineStartContinuousTargetEqualsAnchorOffset() {
        let lh: CGFloat = 52.5
        let anchor: CGFloat = 140
        let maxOff: CGFloat = 10_000
        for line in 1..<20 {
            let cont = ScrollTarget.continuousOffset(line: line - 1, progress: 1.0,
                                                     lineHeight: lh, anchorY: anchor, maxOffset: maxOff)
            let anchorOff = ScrollTarget.anchorOffset(line: line, lineHeight: lh, anchorY: anchor, maxOffset: maxOff)
            XCTAssertEqual(cont, anchorOff, accuracy: 0.001, "第 \(line) 行行首：连续目标必须等于该行锚点")
        }
        // 反推往返：从锚点偏移能回到同一行（前 1 行被顶部边界 clamp 到 0，从第 2 行起验证）
        for line in 2..<20 {
            let anchorOff = ScrollTarget.anchorOffset(line: line, lineHeight: lh, anchorY: anchor, maxOffset: maxOff)
            let back = ScrollTarget.anchorLine(offset: anchorOff, anchorY: anchor, lineHeight: lh, lineCount: 40)
            XCTAssertEqual(back, line, "锚点偏移反推应落在同一行（line=\(line)）")
        }
    }

    /// 回弹越界：负偏移 / 超界偏移反推行号应夹到合法范围
    func testAnchorLineClampsOutOfRangeOffsets() {
        XCTAssertEqual(ScrollTarget.anchorLine(offset: -500, anchorY: 140, lineHeight: 52, lineCount: 20), 0)
        XCTAssertEqual(ScrollTarget.anchorLine(offset: 999_999, anchorY: 140, lineHeight: 52, lineCount: 20), 19)
    }

    /// 弹簧起点越界（回弹中）第一帧即夹回 [0, maxOffset]，不会停在界外
    func testSpringStepClampsStartingOutOfBounds() {
        var high = FollowSpring(offset: 500, omega: 20)
        high.step(to: 500, dt: 1.0 / 120.0, maxOffset: 100)
        XCTAssertLessThanOrEqual(high.offset, 100)
        var low = FollowSpring(offset: -50, omega: 20)
        low.step(to: 0, dt: 1.0 / 120.0, maxOffset: 100)
        XCTAssertGreaterThanOrEqual(low.offset, 0)
    }
}
