import Foundation

/// 极简跟读对齐器：拼音键 + 局部匹配 + 单调前进 + 跳段找回。
///
/// 与 `FollowEngine`（复杂 DP 对齐）相比，此实现只取识别结果的尾部几个字做匹配，
/// 行为简单可预测。「插话原地等待」是隐式的：插话内容对不上稿子，三个步骤都不命中，
/// cursor 原地不动。
///
/// 下标口径（Phase 3 统一）：`follow` 的输入/输出全部是 **token 下标**
/// （与 `ScriptIndex.tokens` 一一对应：中文逐字 1 token、英文单词整词 1 token、数字逐位 1 token）。
/// 稿件侧键取 `ScriptIndex.tokenKeys`，识别侧键取 `keys(_:)`——两者都走 `ScriptIndex.tokenize`
/// 同一个分词器，保证「识别 → 游标」全程同一口径：
/// - 英文单词（如 `CueLine`）整词 1 键（旧实现按字符拆成 7 个键，与 token 游标错位）；
/// - 独立数字逐位转中文读法（稿件「2026」与识别「二零二六」/「2026」都得到 er,ling,er,liu）。
public enum FollowMatcher {

    /// 文本 → token 级拼音键，与稿件同一分词口径（`ScriptIndex.tokenize`）：
    /// 汉字逐字转无声调拼音；英文整词小写；独立数字逐位转中文读法；去标点。
    /// 稿子和识别结果都用它处理（稿件侧等价于 `ScriptIndex.tokenKeys`）。
    public static func keys(_ s: String) -> [String] {
        ScriptIndex.tokenize(s).map(\.key)
    }

    /// 最长公共子序列：容忍漏字、多字。
    private static func lcs(_ a: [String], _ b: [String]) -> Int {
        var row = Array(repeating: 0, count: b.count + 1)
        for x in a {
            var diag = 0
            for (j, y) in b.enumerated() {
                let up = row[j + 1]
                row[j + 1] = x == y ? diag + 1 : max(up, row[j])
                diag = up
            }
        }
        return row[b.count]
    }

    /// 返回新光标（已念完的 token 数，token 下标）——返回值可直接喂给 `FollowEngine.setCursor`。
    ///
    /// - Parameters:
    ///   - cursor: 当前光标（下一个未念 token 的下标；与 `ScriptIndex.tokens` 同一域）
    ///   - script: 稿子 token 级拼音键数组（`ScriptIndex.tokenKeys`，下标即 token 下标）
    ///   - heard: 识别结果的 token 级拼音键数组（`keys(_:)` 产物，全量累积即可，内部只看尾部）
    ///   - nearWindow: 步骤 1 近处前看窗口（默认 12）
    ///   - nearMatch: 步骤 1 近处需连续精确匹配的字数（默认 3，插话误触发时调 4）
    ///   - fuzzyWindow: 步骤 2 模糊匹配前看窗口（默认 16，收紧避免跟读跑远）
    ///   - fuzzyMin: 步骤 2 模糊匹配最低相似度（默认 0.8，收紧避免同音误跳）
    ///   - skipLen: 步骤 3 跳段需连续匹配的字数（默认 8）
    public static func follow(
        cursor: Int,
        script: [String],
        heard: [String],
        nearWindow: Int = 12,
        nearMatch: Int = 3,
        fuzzyWindow: Int = 16,
        fuzzyMin: Double = 0.8,
        skipLen: Int = 8
    ) -> Int {
        guard heard.count >= nearMatch, cursor < script.count else { return cursor }

        // 1. 近处连续 N 个字精确对上，马上跟（插话回来更快）
        let lastN = Array(heard.suffix(nearMatch))
        let near = min(script.count, cursor + nearWindow)
        if near > cursor {
            for e in (cursor + 1)...near where e >= nearMatch && Array(script[(e - nearMatch)..<e]) == lastN {
                return e
            }
        }

        // 2. 前方 fuzzyWindow 字内模糊匹配（容忍漏字/多字/同音误听）
        let tail = Array(heard.suffix(skipLen))
        let end = min(script.count, cursor + fuzzyWindow)
        var best = cursor
        var bestScore = 0.0
        if end > cursor {
            for e in (cursor + 1)...end where script[e - 1] == tail.last {
                let part = Array(script[max(0, e - tail.count)..<e])
                let similarity = Double(lcs(tail, part)) / Double(tail.count)
                let score = similarity - Double(e - cursor) * 0.003 // 越远扣分越多
                if similarity >= fuzzyMin && score > bestScore {
                    best = e
                    bestScore = score
                }
            }
        }
        if best != cursor { return best }

        // 3. 跳段：连续 skipLen 字对上，且后文只出现一次
        guard heard.count >= skipLen, script.count >= cursor + skipLen else { return cursor }
        let hits = ((cursor + skipLen)...script.count).filter {
            Array(script[($0 - skipLen)..<$0]) == tail
        }
        return hits.count == 1 ? hits[0] : cursor
    }
}
