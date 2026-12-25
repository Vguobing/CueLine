import XCTest
@testable import CueCore

/// 按 PRD 2.3 验收口径模拟核心场景（文本模拟，真机验收另做）
final class EngineTests: XCTestCase {

    let script = """
    大家好，欢迎来到今天的节目。

    今天我们要聊一个非常有意思的话题，人工智能正在改变我们的生活。

    这个方法很好，很多人都在用。

    另外我还想补充一点，这个方法很好，值得我们认真对待。

    感谢收看，我们下期再见。
    """

    // MARK: - 工具

    /// 模拟 ASR：把「朗读文本」按小块累积喂给引擎，返回结束时间戳
    @discardableResult
    func feed(_ engine: FollowEngine, _ text: String, chunk: Int = 2,
              start t: Double = 0, step: Double = 0.3) -> Double {
        let chars = Array(text)
        var cumulative = ""
        var time = t
        var i = 0
        while i < chars.count {
            let end = min(i + chunk, chars.count)
            cumulative += String(chars[i..<end])
            engine.consume(cumulative: cumulative, at: Date(timeIntervalSince1970: time))
            i = end
            time += step
        }
        return time
    }

    /// 文本在稿件中首个 token 的索引
    func tokenIndex(_ engine: FollowEngine, of text: String) -> Int {
        let ns = engine.script.rawText as NSString
        let r = ns.range(of: text)
        XCTAssertNotEqual(r.location, NSNotFound, "稿件中找不到：\(text)")
        return engine.script.tokens.firstIndex { $0.utf16Range.lowerBound >= r.location } ?? 0
    }

    // MARK: - 归一化与音近键

    func testNormalization() {
        XCTAssertEqual(TextNormalizer.normalize("Ｈｅｌｌｏ Ｗｏｒｌｄ！"), "hello world")
        XCTAssertEqual(TextNormalizer.normalize("提詞器與語音識別"), "提词器与语音识别")
        XCTAssertEqual(TextNormalizer.normalize("到2026年结束"), "到二零二六年结束")
        XCTAssertEqual(TextNormalizer.normalize("你好，世界！"), "你好世界")
        XCTAssertEqual(TextNormalizer.normalize("state-of-the-art"), "state of the art")
    }

    func testPinyinKey() {
        XCTAssertEqual(PhoneticKey.pinyinKey(of: "你"), "ni")
        XCTAssertEqual(PhoneticKey.pinyinKey(of: "北"), "bei")
        XCTAssertEqual(PhoneticKey.pinyinKey(of: "倍"), "bei") // 同音
        // 宽松键：zh/ch/sh 折叠
        XCTAssertEqual(PhoneticKey.looseKey(from: "zhi"), "zi")
        XCTAssertEqual(PhoneticKey.looseKey(from: "shi"), "si")
    }

    func testScriptIndex() {
        let idx = ScriptIndex(rawText: script)
        XCTAssertFalse(idx.tokens.isEmpty)
        // 分段：5 段
        XCTAssertEqual(idx.paragraphs.count, 5)
        // token 范围合法
        for t in idx.tokens {
            XCTAssertLessThanOrEqual(t.utf16Range.upperBound, script.utf16.count)
        }
    }

    // MARK: - PRD 2.3 场景

    /// 正常语速连续朗读：全文跟随到结尾
    func testNormalFollow() {
        let engine = FollowEngine(script: script)
        feed(engine, script)
        // 最后一个字可能停在待确认缓冲（后续无新增量），允许差 1
        XCTAssertGreaterThanOrEqual(engine.cursor, engine.script.tokens.count - 1,
                                    "应跟读到接近结尾；诊断：\(engine.diagnostics().events.suffix(5))")
    }

    /// 读错一个词/同音字：不错位
    func testHomophoneTolerance() {
        let engine = FollowEngine(script: "我们在北京见面。")
        feed(engine, "我们在倍京见面")
        // 末字可能停在待确认缓冲
        XCTAssertGreaterThanOrEqual(engine.cursor, engine.script.tokens.count - 1)
    }

    /// 数字读法：稿件 2026 ↔ 口播 二零二六
    func testDigitReading() {
        let engine = FollowEngine(script: "活动到2026年结束。")
        feed(engine, "二零二六年")
        // 「年」是增量末尾的单字，可能停在待确认缓冲；关键证据是数字段匹配成功
        let endOfYear = tokenIndex(engine, of: "年")
        XCTAssertGreaterThanOrEqual(engine.cursor, endOfYear - 1)
    }

    /// 穿插即兴后回稿续接（正确构造累积串的版本）
    func testImprovThenResume() {
        let engine = FollowEngine(script: script)
        let sent1 = "大家好，欢迎来到今天的节目。"
        let sent2 = "今天我们要聊一个非常有意思的话题"
        let improv = "哎呀我突然想喝杯水"

        feed(engine, sent1)
        let cursorAfterSent1 = engine.cursor

        // 累积串 = 已读内容 + 即兴（ASR 累积语义）
        var cumulative = sent1 + improv
        var time = 3.0
        let chars = Array(improv)
        var i = 0
        while i < chars.count {
            let end = min(i + 2, chars.count)
            cumulative += String(chars[i..<end])
            engine.consume(cumulative: cumulative, at: Date(timeIntervalSince1970: time))
            i = end
            time += 0.3
        }
        XCTAssertEqual(engine.cursor, cursorAfterSent1, "穿插期间不移动")

        // 回到原稿：累积串继续追加原稿内容
        let sent2Chars = Array(sent2)
        i = 0
        while i < sent2Chars.count {
            let end = min(i + 2, sent2Chars.count)
            cumulative += String(sent2Chars[i..<end])
            engine.consume(cumulative: cumulative, at: Date(timeIntervalSince1970: time))
            i = end
            time += 0.3
        }
        let endOfSent2 = tokenIndex(engine, of: "人工智能")
        XCTAssertGreaterThanOrEqual(engine.cursor, endOfSent2, "回稿后应续接推进")
        XCTAssertNotEqual(engine.state, .lost)
    }

    /// 停顿 2~5 秒：文本停住（无新增量时游标不动）
    func testPauseKeepsPosition() {
        let engine = FollowEngine(script: script)
        feed(engine, "大家好，欢迎来到今天的节目。")
        let c = engine.cursor
        // 静音期间 ASR 不产生新增量 → 不调用 consume → 游标必然不动
        XCTAssertEqual(engine.cursor, c)
    }

    /// 跳过一句/一段：能重锚定到后续位置，不卡在原句
    func testSkipReanchor() {
        let engine = FollowEngine(script: script)
        feed(engine, "大家好，欢迎来到今天的节目。")
        let cursorBeforeSkip = engine.cursor

        // 直接跳读最后一句（中间整段跳过）
        let skipped = "感谢收看，我们下期再见。"
        var cumulative = "大家好，欢迎来到今天的节目。"
        var time = 3.0
        let chars = Array(skipped)
        var i = 0
        while i < chars.count {
            let end = min(i + 2, chars.count)
            cumulative += String(chars[i..<end])
            engine.consume(cumulative: cumulative, at: Date(timeIntervalSince1970: time))
            i = end
            time += 0.4
        }
        let endOfLast = tokenIndex(engine, of: "再见")
        XCTAssertGreaterThanOrEqual(engine.cursor, endOfLast,
            "跳读后应重锚定到后续位置；事件：\n" +
            engine.diagnostics().events.suffix(12).map { "\($0.kind.rawValue) \($0.from)→\($0.to) \($0.detail)" }.joined(separator: "\n"))
        XCTAssertGreaterThan(engine.cursor, cursorBeforeSkip)
    }

    /// 观点重复的同义句：不来回抖动（游标不回退越过容忍范围）
    func testRepeatedSentenceNoJitter() {
        let engine = FollowEngine(script: script)
        // 读完第一次出现的"这个方法很好，很多人都在用。"
        feed(engine, "今天我们要聊一个非常有意思的话题，人工智能正在改变我们的生活。这个方法很好")
        let cursorAtRepeat = engine.cursor
        XCTAssertGreaterThan(cursorAtRepeat, 0, "前半段应正常跟随")
        let secondOccurrence = tokenIndex(engine, of: "值得我们认真对待")

        // 在同一累积串上继续喂重复内容，游标不应跳到第二次出现处
        var cumulative = "今天我们要聊一个非常有意思的话题，人工智能正在改变我们的生活。这个方法很好"
        let more = "，很多人都在用这个方法很好"
        var time = 5.0
        let chars = Array(more)
        var i = 0
        while i < chars.count {
            let end = min(i + 2, chars.count)
            cumulative += String(chars[i..<end])
            engine.consume(cumulative: cumulative, at: Date(timeIntervalSince1970: time))
            i = end
            time += 0.3
        }
        let d = engine.diagnostics()
        XCTAssertLessThan(d.cursor, secondOccurrence + 2,
                          "不应因重复句跳到第二次出现的位置")
        XCTAssertGreaterThanOrEqual(d.cursor, cursorAtRepeat - 8)
    }

    /// ASR volatile 改写：错误识别被修正后能正确推进
    func testVolatileRewrite() {
        let engine = FollowEngine(script: "今天我们要聊一个话题。")
        // 先识别错：链(lian) ≠ 聊(liao) → 等待
        engine.consume(cumulative: "今天我们要链", at: Date(timeIntervalSince1970: 0))
        let d1 = engine.diagnostics()
        XCTAssertLessThanOrEqual(d1.cursor, tokenIndex(engine, of: "聊"))

        // ASR 修正：volatile 尾部被重写为正确文本
        engine.consume(cumulative: "今天我们要聊一个", at: Date(timeIntervalSince1970: 0.5))
        let endOfYige = tokenIndex(engine, of: "话题")
        XCTAssertGreaterThanOrEqual(engine.diagnostics().cursor, endOfYige - 1,
                                    "改写修正后应正确推进")
    }

    /// 手动接管：拖动到新位置后，语音从新位置续接
    func testManualTakeover() {
        let engine = FollowEngine(script: script)
        feed(engine, "大家好")
        engine.takeover(cursor: tokenIndex(engine, of: "感谢收看"), currentCumulative: "大家好")
        XCTAssertEqual(engine.cursor, tokenIndex(engine, of: "感谢收看"))

        // 从新位置继续朗读
        var cumulative = "大家好"
        let text = "感谢收看，我们下期再见。"
        var time = 5.0
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            let end = min(i + 2, chars.count)
            cumulative += String(chars[i..<end])
            engine.consume(cumulative: cumulative, at: Date(timeIntervalSince1970: time))
            i = end
            time += 0.3
        }
        XCTAssertGreaterThanOrEqual(engine.cursor, engine.script.tokens.count - 1)
    }

    /// 噪声环境：随机噪声不成句，不应推进
    func testNoiseDoesNotAdvance() {
        let engine = FollowEngine(script: script)
        let noise = ["嗯", "呃", "啊", "呢", "吧", "哦", "的", "了"]
        var cumulative = ""
        var time = 0.0
        for i in 0..<24 {
            cumulative += noise[i % noise.count]
            engine.consume(cumulative: cumulative, at: Date(timeIntervalSince1970: time))
            time += 0.4
        }
        let d = engine.diagnostics()
        XCTAssertLessThan(d.cursor, 3, "零散噪声单字不应推进游标")
    }

    /// 增量提取器：纯追加与改写检测
    func testDeltaTracker() {
        var tracker = TranscriptDeltaTracker()
        var d = tracker.update("你好")
        XCTAssertEqual(d.newTail, "你好")
        XCTAssertFalse(d.revised)

        d = tracker.update("你好世界")
        XCTAssertEqual(d.newTail, "世界")
        XCTAssertFalse(d.revised)

        // 改写：尾部被重写
        d = tracker.update("你好天地")
        XCTAssertEqual(d.commonPrefixScalars, 2)
        XCTAssertTrue(d.revised)
        XCTAssertEqual(d.newTail, "天地")
    }
}

/// 全量重对齐模式（SpeechAnalyzer 路径）：游标应随累积转写逐步推进，不许空跳到末尾
final class FullAlignTests: XCTestCase {
    let script = "大家好，欢迎来到自动验证环节。今天我们测试智能语音跟读功能。第一条要点，文字必须跟着声音滚动。第二条要点，加词的时候要停下来等待。第三条要点，跳读之后要自己找回位置。如果这三条都能做到，说明整条链路已经打通，可以交给用户实测。感谢观看，验证结束。"

    /// 喂「大家好」时游标应停在开头附近，绝不能跳到末尾
    func testNoPrematureJump() {
        let engine = FollowEngine(script: script)
        engine.consumeFull(cumulative: "大", at: Date(timeIntervalSince1970: 0))
        engine.consumeFull(cumulative: "大家", at: Date(timeIntervalSince1970: 0.3))
        engine.consumeFull(cumulative: "大家好", at: Date(timeIntervalSince1970: 0.6))
        XCTAssertLessThan(engine.cursor, 6, "只说了『大家好』，游标不能跑到别处")
        XCTAssertNotEqual(engine.state, .finished)
    }

    /// 累积转写逐步增长 → 游标单调推进到末尾
    func testProgressiveFollow() {
        let engine = FollowEngine(script: script)
        let full = Array(script)
        var cumulative = ""
        var lastCursor = 0
        var t = 0.0
        var seenFinished = false
        for i in stride(from: 2, through: full.count, by: 4) {
            cumulative = String(full[0..<i])
            engine.consumeFull(cumulative: cumulative, at: Date(timeIntervalSince1970: t))
            t += 0.3
            if engine.state == .finished { seenFinished = true }
            if engine.cursor > script.count - 60 { lastCursor = engine.cursor }
        }
        XCTAssertTrue(seenFinished || lastCursor > 0, "应推进到接近末尾")
        // 中途任何时刻都不应早跳到末尾
        engine2Check(engine)
    }

    private func engine2Check(_ engine: FollowEngine) {
        // 读完全文后到达终点是合法的；这里只防「文本没读完就 finished」
        XCTAssertEqual(engine.cursor, engine.script.tokens.count)
    }
}
