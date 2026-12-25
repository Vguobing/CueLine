import XCTest
@testable import CueCore

/// 文本归一化、音近键、稿件索引与增量转写提取的基础测试。
/// Phase 4 清理：依赖已删除的 FollowEngine.consume/consumeFull（旧 DP 对齐）的用例已移除；
/// 仍在用的 FollowEngine 控制接口测试见 FollowEngineControlTests / TDDContractTests。
final class EngineTests: XCTestCase {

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
        let script = """
        大家好，欢迎来到今天的节目。

        今天我们要聊一个非常有意思的话题，人工智能正在改变我们的生活。

        这个方法很好，很多人都在用。

        另外我还想补充一点，这个方法很好，值得我们认真对待。

        感谢收看，我们下期再见。
        """
        let idx = ScriptIndex(rawText: script)
        XCTAssertFalse(idx.tokens.isEmpty)
        // 分段：5 段
        XCTAssertEqual(idx.paragraphs.count, 5)
        // token 范围合法
        for t in idx.tokens {
            XCTAssertLessThanOrEqual(t.utf16Range.upperBound, script.utf16.count)
        }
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
