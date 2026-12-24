import XCTest
@testable import CueCore

final class DumpTests: XCTestCase {
    func testDumpTokens() {
        let script = """
        大家好，欢迎来到今天的节目。

        今天我们要聊一个非常有意思的话题，人工智能正在改变我们的生活。

        这个方法很好，很多人都在用。

        另外我还想补充一点，这个方法很好，值得我们认真对待。

        感谢收看，我们下期再见。
        """
        let idx = ScriptIndex(rawText: script)
        for (i, t) in idx.tokens.enumerated() {
            print("\(i):\(t.raw)=\(t.key)")
        }
        print("TOTAL: \(idx.tokens.count)")
    }
}
