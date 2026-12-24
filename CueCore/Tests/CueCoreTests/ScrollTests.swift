import XCTest
@testable import CueCore

final class ScrollTests: XCTestCase {
    /// 匀速模式：时间积分正确且时钟跳变安全
    func testAdvance() {
        let sc = ScrollController()
        let t0 = Date(timeIntervalSince1970: 0)
        XCTAssertEqual(sc.advance(now: t0, speed: 100), 0) // 首帧基线
        let d1 = sc.advance(now: t0.addingTimeInterval(0.5), speed: 100)
        XCTAssertEqual(d1, 50, accuracy: 0.001)
        sc.apply(delta: d1, maxOffset: 1000)
        XCTAssertEqual(sc.offset, 50)
        // 时钟跳变（后台恢复）不产生巨步
        let d2 = sc.advance(now: t0.addingTimeInterval(10), speed: 100)
        XCTAssertEqual(d2, 0)
    }

    /// 语音跟读：模拟真实朗读节奏（目标每 0.3s 前移约 10pt），应平滑跟随。
    /// minVelocity 为视图层默认的追赶地板（消除低通导致的稳态滞后）
    func testVoiceTrackingFollowsReadingPace() {
        let sc = ScrollController()
        let dt: TimeInterval = 1.0 / 60.0
        var maxStep: CGFloat = 0
        var prev: CGFloat = 0
        var target: CGFloat = 0
        for step in 0..<10 {
            target = CGFloat((step + 1) * 10)
            for _ in 0..<18 { // 0.3s
                sc.voiceTrackingTick(target: target, dt: dt, maxOffset: 2000,
                                     featherFraction: 0.13, maxVelocity: 200, minVelocity: 35)
                maxStep = max(maxStep, abs(sc.offset - prev))
                prev = sc.offset
            }
        }
        XCTAssertLessThan(maxStep, 12, "单帧位移不应跳变（无抽搐）")
        XCTAssertGreaterThan(sc.offset, 88, "应紧跟朗读进度（滞后 <12pt）")
        // 收尾：最后 4 秒内滚到目标
        for _ in 0..<240 { sc.voiceTrackingTick(target: 100, dt: dt, maxOffset: 2000, minVelocity: 35) }
        XCTAssertGreaterThan(sc.offset, 98, "最终应收敛到目标附近")
        XCTAssertLessThanOrEqual(sc.offset, 100)
    }

    /// 语音跟读：等待（目标不变）时滚动应停下，不匀速滑行
    func testVoiceTrackingStopsWhenWaiting() {
        let sc = ScrollController()
        let dt: TimeInterval = 1.0 / 60.0
        var target: CGFloat = 0
        for step in 0..<10 {
            target = CGFloat((step + 1) * 10)
            for _ in 0..<18 { sc.voiceTrackingTick(target: target, dt: dt, maxOffset: 2000, minVelocity: 35) }
        }
        for _ in 0..<300 { sc.voiceTrackingTick(target: 100, dt: dt, maxOffset: 2000, minVelocity: 35) }
        XCTAssertEqual(sc.offset, 100, accuracy: 2.0, "应收敛到目标")
        // 再等 2 秒后：最后 1 秒位移应 < 1pt（停住）
        for _ in 0..<120 { sc.voiceTrackingTick(target: 100, dt: dt, maxOffset: 2000, minVelocity: 35) }
        let before = sc.offset
        for _ in 0..<60 { sc.voiceTrackingTick(target: 100, dt: dt, maxOffset: 2000, minVelocity: 35) }
        XCTAssertLessThan(abs(sc.offset - before), 1.0, "等待时不应持续滑行")
    }

    /// 边界夹取
    func testClamp() {
        let sc = ScrollController()
        sc.seek(to: -50, maxOffset: 100)
        XCTAssertEqual(sc.offset, 0)
        sc.seek(to: 500, maxOffset: 100)
        XCTAssertEqual(sc.offset, 100)
        XCTAssertTrue(sc.didReachEnd)
    }
}
