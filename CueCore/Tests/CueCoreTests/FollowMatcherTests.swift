import XCTest
@testable import CueCore

/// 极简跟读对齐器（FollowMatcher）的行为验证。
/// 锁死四条核心行为：正常跟、插话等待、跳段找回、噪声不推进。
final class FollowMatcherTests: XCTestCase {

    /// TDD-1：正常逐字跟读，cursor 随朗读单调推进
    func testNormalFollow() {
        let script = FollowMatcher.keys("大家好欢迎来到今天的节目")
        var cursor = 0

        cursor = FollowMatcher.follow(cursor: cursor, script: script, heard: FollowMatcher.keys("大家"))
        XCTAssertEqual(cursor, 0, "2 字不够 3 字门槛，不应推进")

        cursor = FollowMatcher.follow(cursor: cursor, script: script, heard: FollowMatcher.keys("大家好"))
        XCTAssertEqual(cursor, 3, "3 字精确对上应推进到 3")

        cursor = FollowMatcher.follow(cursor: cursor, script: script, heard: FollowMatcher.keys("大家好欢迎"))
        XCTAssertEqual(cursor, 5, "继续推进到 5")

        cursor = FollowMatcher.follow(cursor: cursor, script: script, heard: FollowMatcher.keys("大家好欢迎来到"))
        XCTAssertEqual(cursor, 7, "推进到 7")
    }

    /// TDD-2：插话时原地等待，说回原稿后继续
    func testImprovHoldsThenResumes() {
        let script = FollowMatcher.keys("大家好欢迎来到")
        var cursor = FollowMatcher.follow(cursor: 0, script: script, heard: FollowMatcher.keys("大家好"))
        XCTAssertEqual(cursor, 3)

        // 插话 1 字「嗯」：对不上稿子，原地等
        cursor = FollowMatcher.follow(cursor: cursor, script: script, heard: FollowMatcher.keys("大家好嗯"))
        XCTAssertEqual(cursor, 3, "插话内容对不上稿子，应原地等待")

        // 说回原稿「欢迎」：应续接推进
        cursor = FollowMatcher.follow(cursor: cursor, script: script, heard: FollowMatcher.keys("大家好嗯欢迎"))
        XCTAssertGreaterThan(cursor, 3, "说回原稿后应继续推进")
    }

    /// TDD-3：跳段后找回位置（读到后文）
    func testSkipReanchor() {
        let script = FollowMatcher.keys("大家好欢迎来到今天的节目感谢收看我们下期再见")
        var cursor = FollowMatcher.follow(cursor: 0, script: script, heard: FollowMatcher.keys("大家好"))
        XCTAssertEqual(cursor, 3)

        // 跳过中间，直接读最后一句
        cursor = FollowMatcher.follow(cursor: cursor, script: script, heard: FollowMatcher.keys("大家好感谢收看我们下期再见"))
        XCTAssertGreaterThan(cursor, 12, "跳段后应找回后文位置，不能停在开头")
    }

    /// TDD-4：噪声/无关内容不推进
    func testNoiseDoesNotAdvance() {
        let script = FollowMatcher.keys("大家好欢迎来到")
        var cursor = FollowMatcher.follow(cursor: 0, script: script, heard: FollowMatcher.keys("大家好"))
        XCTAssertEqual(cursor, 3)

        // 与稿子无关的内容，不应推进
        cursor = FollowMatcher.follow(cursor: cursor, script: script, heard: FollowMatcher.keys("大家好乱七八糟"))
        XCTAssertEqual(cursor, 3, "噪声内容对不上稿子，不应推进")
    }

    /// TDD-5：拼音键生成正确（同音字、去声调、去标点）
    func testKeys() {
        let k = FollowMatcher.keys("大家好，欢迎！")
        XCTAssertEqual(k, ["da", "jia", "hao", "huan", "ying"], "去标点 + 转无声调拼音")
    }
}
