import XCTest
@testable import CueCore

/// Phase 3（P0）跟读正确性：统一下标口径的 token 域行为测试。
///
/// 口径：`engine.cursor` 是 `ScriptIndex.tokens` 的下标；稿件侧键取 `ScriptIndex.tokenKeys`，
/// 识别侧键取 `FollowMatcher.keys(累积转写)`——两者走同一个分词器
/// （中文逐字 / 英文整词 / 独立数字逐位转中文读法），
/// 所以 `FollowMatcher.follow` 的输入与输出都是 token 下标。
/// 覆盖：英文单词、数字/年份、中英混排、纯中文回归、插话等待、跳读找回。
final class FollowMatcherTokenDomainTests: XCTestCase {

    /// 模拟 App 层接线：稿件侧 = ScriptIndex.tokenKeys，识别侧 = FollowMatcher.keys(累积转写)
    private func follow(cursor: Int, scriptText: String, heardText: String) -> Int {
        let index = ScriptIndex(rawText: scriptText)
        return FollowMatcher.follow(cursor: cursor, script: index.tokenKeys,
                                    heard: FollowMatcher.keys(heardText))
    }

    // MARK: - 键序列口径

    /// 稿件侧 tokenKeys 与 tokens 一一对应；识别侧 keys 与稿件同口径（同一分词器）
    func testTokenKeysAlignWithTokensAndHeardKeys() {
        let text = "欢迎使用 CueLine 2026 提词器"
        let index = ScriptIndex(rawText: text)
        XCTAssertEqual(index.tokenKeys.count, index.tokens.count)
        XCTAssertEqual(index.tokenKeys, index.tokens.map(\.key))
        XCTAssertEqual(index.tokenKeys,
                       ["huan", "ying", "shi", "yong", "cueline", "er", "ling", "er", "liu", "ti", "ci", "qi"])
        // 识别侧同一段文本必须得到完全相同的键序列
        XCTAssertEqual(FollowMatcher.keys(text), index.tokenKeys)

        // 英文单词：整词 1 token = 1 键（旧实现按字符拆成 7 个键，与 token 游标错位）
        XCTAssertEqual(FollowMatcher.keys("CueLine"), ["cueline"])
        XCTAssertEqual(ScriptIndex(rawText: "CueLine").tokens.count, 1)

        // 数字：逐位转中文读法；「2026」与「二零二六」同键（旧实现 "2026" 得到 ["2","0","2","6"]）
        XCTAssertEqual(FollowMatcher.keys("2026"), ["er", "ling", "er", "liu"])
        XCTAssertEqual(FollowMatcher.keys("2026"), FollowMatcher.keys("二零二六"))
    }

    // MARK: - 英文单词

    /// 英文单词「CueLine」1 token：游标落在它的 token 位置，不能被按字符数键带偏
    func testEnglishWordKeepsCursorInTokenDomain() {
        let script = "今天给大家介绍一款全新的提词工具，它的名字叫 CueLine，它最核心的能力是听懂你读到了哪里。"
        let index = ScriptIndex(rawText: script)
        XCTAssertEqual(index.tokens.count, 38)

        // 读到「……叫 CueLine」
        var cursor = follow(cursor: 0, scriptText: script,
                            heardText: "今天给大家介绍一款全新的提词工具它的名字叫CueLine")
        XCTAssertEqual(cursor, 22, "游标应停在 CueLine 这个 token 之后（旧实现按字符数返回 28，错位 6 个 token）")
        if cursor > 0, cursor <= index.tokens.count {
            XCTAssertEqual(index.tokens[cursor - 1].key, "cueline", "游标前一 token 必须是 CueLine 整词")
        }

        // 继续读完
        cursor = follow(cursor: cursor, scriptText: script,
                        heardText: "今天给大家介绍一款全新的提词工具它的名字叫CueLine它最核心的能力是听懂你读到了哪里")
        XCTAssertEqual(cursor, index.tokens.count, "英文单词后续读应跟到稿末")
    }

    /// 模拟 App 层完整接线：FollowMatcher 返回的 cursor 直接喂给 FollowEngine.setCursor（token 下标域）
    func testMatcherCursorFeedsEngineSetCursorAsTokenIndex() {
        let script = "今天给大家介绍一款全新的提词工具，它的名字叫 CueLine，它最核心的能力是听懂你读到了哪里。"
        let index = ScriptIndex(rawText: script)
        let engine = FollowEngine(script: script)
        let heard = FollowMatcher.keys("今天给大家介绍一款全新的提词工具它的名字叫CueLine")
        let newCursor = FollowMatcher.follow(cursor: engine.cursor, script: index.tokenKeys, heard: heard)
        engine.setCursor(newCursor)
        XCTAssertEqual(engine.cursor, 22)
        if engine.cursor > 0, engine.cursor <= index.tokens.count {
            XCTAssertEqual(index.tokens[engine.cursor - 1].key, "cueline",
                           "engine.cursor 是 token 下标：它的前一格必须正好是 CueLine")
        }
        XCTAssertLessThanOrEqual(engine.cursor, index.tokens.count)
    }

    // MARK: - 数字 / 年份

    /// 稿件「2026」↔ 识别「二零二六」/「2026」都能逐位对上（同键）
    func testDigitsYearFollowsInBothReadings() {
        let script = "活动到2026年结束。"
        let index = ScriptIndex(rawText: script)
        XCTAssertEqual(index.tokens.count, 10)

        // 识别给中文数字读法「二零二六」
        var cursor = follow(cursor: 0, scriptText: script, heardText: "活动到二零二六")
        XCTAssertEqual(cursor, 7, "「二零二六」应匹配到稿件「2026」的 4 个数字 token 之后")
        cursor = follow(cursor: cursor, scriptText: script, heardText: "活动到二零二六年结束")
        XCTAssertEqual(cursor, index.tokens.count, "读完「年结束」应到稿末")

        // 识别给阿拉伯数字「2026」且结尾停在数字上：必须逐位对到稿件「2026」（旧实现按字符数键对不上）
        var cursorArabic = follow(cursor: 0, scriptText: script, heardText: "活动到2026")
        XCTAssertEqual(cursorArabic, 7, "阿拉伯数字「2026」应逐位匹配稿件「2026」，游标 = 7")
        cursorArabic = follow(cursor: cursorArabic, scriptText: script, heardText: "活动到2026年结束")
        XCTAssertEqual(cursorArabic, index.tokens.count)

        // 识别给阿拉伯数字「2026」也能对上
        var cursor2 = follow(cursor: 0, scriptText: script, heardText: "活动到2026年结束")
        XCTAssertEqual(cursor2, index.tokens.count)

        // 反向：稿件写中文数字、识别给阿拉伯数字
        let scriptCN = "活动到二零二六年结束。"
        let cursor3 = follow(cursor: 0, scriptText: scriptCN, heardText: "活动到2026年结束")
        XCTAssertEqual(cursor3, ScriptIndex(rawText: scriptCN).tokens.count)
    }

    // MARK: - 中英混排

    /// 中英混排（中文 + 英文整词 + 数字）：逐段推进游标始终是 token 下标
    func testMixedChineseEnglishDigitsFollow() {
        let script = "欢迎使用 CueLine 2026 提词器，感谢收看。"
        let index = ScriptIndex(rawText: script)
        XCTAssertEqual(index.tokens.count, 16)

        var cursor = follow(cursor: 0, scriptText: script, heardText: "欢迎使用CueLine")
        XCTAssertEqual(cursor, 5, "「欢迎使用 CueLine」后游标 = 5（CueLine 是第 5 个 token）")

        cursor = follow(cursor: cursor, scriptText: script, heardText: "欢迎使用CueLine2026")
        XCTAssertEqual(cursor, 9, "数字 2026 占 4 个 token（逐位），游标 = 9")

        cursor = follow(cursor: cursor, scriptText: script,
                        heardText: "欢迎使用CueLine2026提词器感谢收看")
        XCTAssertEqual(cursor, index.tokens.count, "读完中英混排稿应到稿末")

        // 识别把 2026 念成「二零二六」：同样跟得上
        let cursor2 = follow(cursor: 0, scriptText: script,
                             heardText: "欢迎使用CueLine二零二六提词器感谢收看")
        XCTAssertEqual(cursor2, index.tokens.count)
    }

    // MARK: - 纯中文回归

    /// 纯中文：与旧 FollowMatcherTests 同一场景（逐字推进），稿件侧改成 tokenKeys 后语义不变
    func testPureChineseRegression() {
        let script = "大家好欢迎来到今天的节目"
        let index = ScriptIndex(rawText: script)
        XCTAssertEqual(index.tokenKeys, ["da", "jia", "hao", "huan", "ying", "lai", "dao",
                                         "jin", "tian", "de", "jie", "mu"])

        var cursor = follow(cursor: 0, scriptText: script, heardText: "大家")
        XCTAssertEqual(cursor, 0, "2 字不够 3 字门槛，不应推进")
        cursor = follow(cursor: cursor, scriptText: script, heardText: "大家好")
        XCTAssertEqual(cursor, 3)
        cursor = follow(cursor: cursor, scriptText: script, heardText: "大家好欢迎")
        XCTAssertEqual(cursor, 5)
        cursor = follow(cursor: cursor, scriptText: script, heardText: "大家好欢迎来到")
        XCTAssertEqual(cursor, 7)
    }

    // MARK: - 插话原地等待 / 跳读找回 不回归（混排稿件）

    /// 插话（含英文单词稿件）时原地等待，说回原稿后从当前 token 继续
    func testImprovHoldsThenResumesWithEnglishToken() {
        let script = "大家好欢迎使用CueLine提词器"
        let index = ScriptIndex(rawText: script)
        XCTAssertEqual(index.tokens.count, 11)

        var cursor = follow(cursor: 0, scriptText: script, heardText: "大家好")
        XCTAssertEqual(cursor, 3)
        cursor = follow(cursor: cursor, scriptText: script, heardText: "大家好欢迎")
        XCTAssertEqual(cursor, 5, "「大家好欢迎」= 5 个 token，游标 = 5")

        // 即兴 4 字：对不上稿子 → 原地等待
        cursor = follow(cursor: cursor, scriptText: script, heardText: "大家好欢迎嗯这个那个")
        XCTAssertEqual(cursor, 5, "插话内容对不上稿子，应原地等待")

        // 说回原稿「使用 CueLine」→ 续接到 CueLine 之后
        cursor = follow(cursor: cursor, scriptText: script, heardText: "大家好欢迎嗯这个那个使用CueLine")
        XCTAssertEqual(cursor, 8, "说回原稿应续接到 CueLine 这个 token 之后")
        if cursor > 0, cursor <= index.tokens.count {
            XCTAssertEqual(index.tokens[cursor - 1].key, "cueline")
        }
    }

    /// 跳读（含英文单词稿件）：跳过一段直接读后文，仍能找回位置（skipLen=8 token 门槛不变）
    func testSkipReanchorWithEnglishToken() {
        let script = "大家好欢迎使用CueLine提词器今天我们讲第一个要点感谢收看我们下期再见"
        let index = ScriptIndex(rawText: script)
        XCTAssertEqual(index.tokens.count, 31)

        var cursor = follow(cursor: 0, scriptText: script, heardText: "大家好")
        XCTAssertEqual(cursor, 3)

        // 跳过中间整段，直接读最后一句
        cursor = follow(cursor: cursor, scriptText: script, heardText: "大家好感谢收看我们下期再见")
        XCTAssertEqual(cursor, 31, "跳读后应重锚定到稿件末尾的最后一句")
        XCTAssertGreaterThan(cursor, index.tokens.count - 8)
    }

    /// 噪声不推进（token 域）：无关内容对不上稿件，游标原地不动
    func testNoiseDoesNotAdvanceInTokenDomain() {
        let script = "大家好欢迎使用CueLine提词器"
        var cursor = follow(cursor: 0, scriptText: script, heardText: "大家好")
        XCTAssertEqual(cursor, 3)
        cursor = follow(cursor: cursor, scriptText: script, heardText: "大家好乱七八糟的东西")
        XCTAssertEqual(cursor, 3, "噪声内容对不上稿子，不应推进")
    }
}
