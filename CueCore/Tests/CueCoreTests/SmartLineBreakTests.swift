import XCTest
@testable import CueCore

/// 待办 2：智能自动断行（按标点气口断句）纯逻辑单测。
/// 结果换算成「行文本」断言，口径与 App 层 LineBreaker 的 lineTexts 一致：
/// 每行 = 从该行首个 token lowerBound 到末个 token upperBound 的原文子串（含 token 间标点，不含行首行尾标点）。
final class SmartLineBreakTests: XCTestCase {

    private func lines(
        _ raw: String,
        options: SmartLineBreak.Options = SmartLineBreak.Options(),
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> (texts: [String], breaks: Set<Int>) {
        let index = ScriptIndex(rawText: raw)
        let breaks = SmartLineBreak.breakBeforeTokenIndices(
            rawText: raw, tokens: index.tokens, options: options
        )
        let tokens = index.tokens
        let ns = raw as NSString
        var texts: [String] = []
        if !tokens.isEmpty {
            var starts = breaks.filter { $0 > 0 && $0 < tokens.count }.sorted()
            starts.append(tokens.count)
            var start = 0
            for b in starts where b > start {
                let lo = tokens[start].utf16Range.lowerBound
                let hi = tokens[b - 1].utf16Range.upperBound
                texts.append(ns.substring(with: NSRange(location: lo, length: hi - lo)))
                start = b
            }
        }
        XCTAssertTrue(breaks.allSatisfy { $0 > 0 && $0 < tokens.count },
                      "断点下标必须在 1..<tokens.count 内：\(breaks)", file: file, line: line)
        return (texts, breaks)
    }

    // MARK: - 1. 用户验证稿全文（15 行）

    func testValidationScriptBreaksIntoFifteenLines() {
        let raw = "大家好，欢迎来到自动验证环节。今天我们测试智能语音跟读功能。第一条要点，文字必须跟着声音滚动。第二条要点，加词的时候要停下来等待。第三条要点，跳读之后要自己找回位置。如果这三条都能做到，说明整条链路已经打通，可以交给用户实测。感谢观看，验证结束。"
        let expected = [
            "大家好",
            "欢迎来到自动验证环节",
            "今天我们测试智能",
            "语音跟读功能",
            "第一条要点",
            "文字必须跟着声音滚动",
            "第二条要点",
            "加词的时候要停下来等待",
            "第三条要点",
            "跳读之后要自己找回位置",
            "如果这三条都能做到",
            "说明整条链路已经打通",
            "可以交给用户实测",
            "感谢观看",
            "验证结束",
        ]
        let result = lines(raw)
        XCTAssertEqual(result.texts, expected)
        XCTAssertEqual(result.breaks.count, 14, "15 行 → 14 个断点")
    }

    // MARK: - 2. 短意群前向合并

    func testShortClauseMergesForward() {
        let result = lines("好，我们开始。")
        XCTAssertEqual(result.texts, ["好，我们开始"])
        XCTAssertTrue(result.breaks.isEmpty, "1 行 → 0 个断点")
    }

    // MARK: - 3. 顿号列表合并成一行

    func testDunhaoListMergesIntoOneLine() {
        let result = lines("苹果、香蕉、橘子、西瓜、梨。")
        XCTAssertEqual(result.texts, ["苹果、香蕉、橘子、西瓜、梨"])
        XCTAssertTrue(result.breaks.isEmpty)
    }

    // MARK: - 4. 超长无标点句均衡切分

    func testLongUnpunctuatedFifteenSplits8Plus7() {
        // 15 字，k=2，target=15/2+0.5=8.0 → 合法边界 cum=8 正中 → 8+7
        let raw = "一二三四五六七八九十甲乙丙丁戊"
        XCTAssertEqual(raw.count, 15)
        let result = lines(raw)
        XCTAssertEqual(result.texts, ["一二三四五六七八", "九十甲乙丙丁戊"])
        XCTAssertEqual(result.breaks, [8])
    }

    func testFourteenCharTieTakesLargerCum() {
        // 14 字，k=2，target=7.5 → cum=7 与 cum=8 并列 → 取较大的 8 → 8+6
        let raw = "一二三四五六七八九十甲乙丙丁"
        XCTAssertEqual(raw.count, 14)
        let result = lines(raw)
        XCTAssertEqual(result.texts, ["一二三四五六七八", "九十甲乙丙丁"])
        XCTAssertEqual(result.breaks, [8])
    }

    func testTwentyTwoCharOnlyLegalSplit11Plus11() {
        // 22 字，k=2，target=11.5 → 合法边界只有 cum=11 → 11+11
        let raw = "一二三四五六七八九十子丑寅卯辰巳午未申酉戌亥"
        XCTAssertEqual(raw.count, 22)
        let result = lines(raw)
        XCTAssertEqual(result.texts, ["一二三四五六七八九十子", "丑寅卯辰巳午未申酉戌亥"])
        XCTAssertEqual(result.breaks, [11])
    }

    // MARK: - 5. 手打换行：硬边界，不跨行合并

    func testManualNewlineIsHardBoundary() {
        // 基本：手打换行强制断行
        let basic = lines("你好\n大家好")
        XCTAssertEqual(basic.texts, ["你好", "大家好"])
        XCTAssertEqual(basic.breaks, [2])

        // 不跨换行合并：2 + 5 = 7 ≤ 11，但中间有手打换行 → 仍是 2 行
        let noCross = lines("好的\n我们开始吧")
        XCTAssertEqual(noCross.texts, ["好的", "我们开始吧"])
        XCTAssertEqual(noCross.breaks, [2])

        // hardStart（换行后首个意群）不参与任何合并：后面跟一个短意群也不并
        let noForward = lines("我们开始\n好")
        XCTAssertEqual(noForward.texts, ["我们开始", "好"])
        XCTAssertEqual(noForward.breaks, [4])
    }

    // MARK: - 6. 后向合并（同一手打行内的拖尾短意群）

    func testBackwardMergeAbsorbsShortTailWithinManualLine() {
        // 换行后：欢迎(2, hardStart) ， 好(1)
        // 前向合并对 hardStart 不生效；后向合并把短尾「好」并入同一行的「欢迎」→ 1 行「欢迎，好」
        let result = lines("我们开始\n欢迎，好。")
        XCTAssertEqual(result.texts, ["我们开始", "欢迎，好"])
        XCTAssertEqual(result.breaks, [4])

        // 更长的拖尾：开头(2) \n 我们开始(4, hardStart) ， 好(1) → 好 并入 我们开始
        let tail = lines("开头\n我们开始，好。")
        XCTAssertEqual(tail.texts, ["开头", "我们开始，好"])
        XCTAssertEqual(tail.breaks, [2])
    }

    // MARK: - 7. 小数点不误断

    func testDecimalPointIsNotPunctuation() {
        // 3.14 的小数点不算句末标点 → 整句 1 行，不在 3 与 14 之间断
        let pi = lines("圆周率是3.14左右")
        XCTAssertEqual(pi.texts, ["圆周率是3.14左右"])
        XCTAssertTrue(pi.breaks.isEmpty)

        // 对照：两侧不是数字时，ASCII `.` 是强标点 → 断行
        //（两侧各 5 字 ≥ minUnits，不会被合并规则吞掉，断点稳定保留）
        let sentence = lines("这是第一句.这是第二句")
        XCTAssertEqual(sentence.texts, ["这是第一句", "这是第二句"])
        XCTAssertEqual(sentence.breaks, [5])
    }

    // MARK: - 8. 英文按逗号气口断行

    func testEnglishSentenceBreaksBeforeWelcome() {
        let raw = "Hello everyone, welcome to the show."
        let index = ScriptIndex(rawText: raw)
        let breaks = SmartLineBreak.breakBeforeTokenIndices(rawText: raw, tokens: index.tokens)
        XCTAssertEqual(breaks, [2], "断点在第 3 个 token（下标 2）welcome 之前")
        XCTAssertEqual(index.tokens[2].raw.lowercased(), "welcome")

        let result = lines(raw)
        XCTAssertEqual(result.texts, ["Hello everyone", "welcome to the show"])
    }

    // MARK: - 9. 空文本 / 单 token

    func testEmptyAndSingleTokenReturnEmptySet() {
        let empty = ScriptIndex(rawText: "")
        XCTAssertTrue(SmartLineBreak.breakBeforeTokenIndices(rawText: "", tokens: empty.tokens).isEmpty)

        let single = ScriptIndex(rawText: "好")
        XCTAssertEqual(single.tokens.count, 1)
        XCTAssertTrue(SmartLineBreak.breakBeforeTokenIndices(rawText: "好", tokens: single.tokens).isEmpty)

        // 纯标点 / 纯空白也没有 token
        let punctOnly = ScriptIndex(rawText: "，。！ ")
        XCTAssertTrue(SmartLineBreak.breakBeforeTokenIndices(rawText: "，。！ ", tokens: punctOnly.tokens).isEmpty)
    }

    // MARK: - 10. 自定义 Options(maxUnits: 6) 切得更碎

    func testCustomMaxUnitsSplitsMoreFinely() {
        let raw = "文字必须跟着声音滚动。"
        let normal = lines(raw)
        XCTAssertEqual(normal.texts, ["文字必须跟着声音滚动"], "默认上限 11：10 字整句 1 行")

        let fine = lines(raw, options: SmartLineBreak.Options(maxUnits: 6))
        // 10 字，max=6 → k=2，target=5.5，合法 cum ∈ [4,6]，3 个里 5/6 并列差 0.5 → 取较大 6 → 6+4
        XCTAssertEqual(fine.texts, ["文字必须跟着", "声音滚动"])
        XCTAssertEqual(fine.breaks, [6])
    }
}
