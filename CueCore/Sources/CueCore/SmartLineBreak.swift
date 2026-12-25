import Foundation

/// 智能自动断行（待办 2）：按标点「气口」把稿件切成一口气一行的意群。
/// 纯逻辑、不依赖 UIKit：App 层 LineBreaker 先拿到「建议断行的 token 下标」，再做宽度兜底换行。
///
/// 算法四步：
/// 1. 间隙分类：token 之间的 gap 里有强标点 / 弱标点 / 换行 → 断句边界；
/// 2. 意群：按边界切出 clause，累加 units（汉字 1.0，其它非空白字符 0.55；内部间隙按非 ASCII 1.0 / ASCII 0.55）；
/// 3. 合并短意群：前向合并 + 后向合并（不跨手打换行）；
/// 4. 超长意群均衡切分：切成 ceil(units / maxUnits) 段，尽量均匀。
///
/// 所有 unit 运算内部换算成「0.01 unit」的整数（1.0 → 100，0.55 → 55），避免浮点误差
/// （例如 20 × 0.55 在 Double 下是 11.000000000000002，会误判为超过上限 11 而多切一刀）。
public enum SmartLineBreak {

    public struct Options: Sendable, Equatable {
        /// 单行上限（中文一个字 = 1 unit）
        public var maxUnits: Double
        /// 短于此的意群尝试与相邻意群合并
        public var minUnits: Double

        public init(maxUnits: Double = 11, minUnits: Double = 4) {
            self.maxUnits = maxUnits
            self.minUnits = minUnits
        }
    }

    // MARK: - 标点集合

    /// 强标点（句末）：。！？；… ! ? ; 以及 ASCII `.`（小数点除外）
    private static let strongPunctuation: Set<Unicode.Scalar> = ["。", "！", "？", "；", "…", "!", "?", ";", "."]
    /// 弱标点（气口）：，、：,:—·（全角与 ASCII 逗号 / 冒号、破折号、间隔号）
    private static let weakPunctuation: Set<Unicode.Scalar> = ["，", "、", "：", ",", ":", "—", "·"]

    private enum SepKind {
        case none, weak, strong, newline
    }

    /// 一个意群（按边界切出的最小单位）
    private struct Clause {
        var startToken: Int
        /// 每个 token 的权重（token 本身 + 意群内部间隙），单位 0.01 unit
        var weights: [Int]
        /// weights 之和
        var units: Int
        /// 手打换行后的首个意群：硬边界，不参与任何合并
        var hardStart: Bool
    }

    /// 合并后的段（一个或多个意群）
    private struct Segment {
        var startToken: Int
        var weights: [Int]
        var units: Int
        var hardStart: Bool

        init(_ clause: Clause) {
            startToken = clause.startToken
            weights = clause.weights
            units = clause.units
            hardStart = clause.hardStart
        }

        mutating func append(_ clause: Clause) {
            weights.append(contentsOf: clause.weights)
            units += clause.units
        }

        mutating func append(_ segment: Segment) {
            weights.append(contentsOf: segment.weights)
            units += segment.units
        }
    }

    // MARK: - 入口

    /// 返回「需要在这些 token 下标之前换行」的集合（不含 0）。
    /// token 与原文关系见 `ScriptIndex` / `ScriptToken`：token 不含标点，标点在相邻 token 的间隙 gap 里。
    public static func breakBeforeTokenIndices(
        rawText: String,
        tokens: [ScriptToken],
        options: Options = Options()
    ) -> Set<Int> {
        let count = tokens.count
        guard count > 1 else { return [] }

        let maxI = max(1, Int((options.maxUnits * 100).rounded()))
        let minI = max(0, Int((options.minUnits * 100).rounded()))

        let ns = rawText as NSString
        let rawLen = ns.length

        func gapText(before index: Int) -> String {
            let prevEnd = max(0, min(tokens[index - 1].utf16Range.upperBound, rawLen))
            let nextStart = max(0, min(tokens[index].utf16Range.lowerBound, rawLen))
            guard nextStart > prevEnd else { return "" }
            return ns.substring(with: NSRange(location: prevEnd, length: nextStart - prevEnd))
        }

        // 1. 间隙分类
        var gapKinds = [SepKind](repeating: .none, count: count)
        var gapTexts = [String](repeating: "", count: count)
        for i in 1..<count {
            let gap = gapText(before: i)
            gapTexts[i] = gap
            gapKinds[i] = classify(gap: gap, previousRaw: tokens[i - 1].raw, nextRaw: tokens[i].raw)
        }

        // 2. 意群：遇到 strong / weak / newline 间隙就在该 token 前结束当前意群、开新意群
        var clauses: [Clause] = []
        clauses.reserveCapacity(count)
        var curStart = 0
        var curHard = false
        let firstWeight = tokenUnits(tokens[0].raw)
        var curWeights = [firstWeight]
        var curUnits = firstWeight

        for i in 1..<count {
            let kind = gapKinds[i]
            if kind == .none {
                // 意群内部间隙：非空白 → 非 ASCII 计 1.0、只含 ASCII 计 0.55；纯空白计 0
                let weight = tokenUnits(tokens[i].raw) + gapUnits(gapTexts[i])
                curWeights.append(weight)
                curUnits += weight
            } else {
                clauses.append(Clause(startToken: curStart, weights: curWeights, units: curUnits, hardStart: curHard))
                curStart = i
                curHard = (kind == .newline)
                let weight = tokenUnits(tokens[i].raw)
                curWeights = [weight]
                curUnits = weight
            }
        }
        clauses.append(Clause(startToken: curStart, weights: curWeights, units: curUnits, hardStart: curHard))

        // 3a. 前向合并：从左到右。条件：(cur < min || next < min) && cur + next <= max；
        //     hardStart 是手打换行的硬边界，不参与任何合并（既不并入前，也不吞并后）。
        var segments: [Segment] = []
        segments.reserveCapacity(clauses.count)
        var ci = 0
        while ci < clauses.count {
            var cur = Segment(clauses[ci])
            ci += 1
            while ci < clauses.count {
                let next = clauses[ci]
                if cur.hardStart || next.hardStart { break }
                if (cur.units < minI || next.units < minI) && cur.units + next.units <= maxI {
                    cur.append(next)
                    ci += 1
                } else {
                    break
                }
            }
            segments.append(cur)
        }

        // 3b. 后向合并：前向合并完成后再扫一遍，仍 < min、不是 hardStart、且与上一段相加 <= max → 并入上一段。
        //     注意：后向合并只检查「被并入的段」不是 hardStart，因此手打换行后同一行里拖尾的短意群
        //     仍会被前一段（哪怕是 hardStart 段）吸收，不会跨过换行符。
        var merged: [Segment] = []
        merged.reserveCapacity(segments.count)
        for seg in segments {
            if let last = merged.last,
               seg.units < minI,
               !seg.hardStart,
               last.units + seg.units <= maxI {
                merged[merged.count - 1].append(seg)
            } else {
                merged.append(seg)
            }
        }

        // 4. 超长段均衡切分，收集所有最终段的起始 token 下标
        var result: Set<Int> = []
        for seg in merged {
            if seg.startToken > 0 {
                result.insert(seg.startToken)
            }
            if seg.units > maxI {
                for start in splitBoundaries(for: seg, maxI: maxI) where start > 0 {
                    result.insert(start)
                }
            }
        }
        return result
    }

    // MARK: - 间隙分类

    private static func classify(gap: String, previousRaw: String, nextRaw: String) -> SepKind {
        guard !gap.isEmpty else { return .none }

        var hasNewline = false
        var sawStrong = false
        var sawWeak = false
        // 小数点：`.` 两侧 token 的 raw 全是数字时不算标点（如 3.14）
        let decimalContext = isAllDigits(previousRaw) && isAllDigits(nextRaw)

        for scalar in gap.unicodeScalars {
            if scalar == "\n" || scalar == "\r" {
                // 按 Unicode 标量判断，覆盖 "\r\n"（它在 Swift 里是一个字素簇，contains("\n") 匹配不到）
                hasNewline = true
            } else if scalar == "." {
                if !decimalContext { sawStrong = true }
            } else if strongPunctuation.contains(scalar) {
                sawStrong = true
            } else if weakPunctuation.contains(scalar) {
                sawWeak = true
            }
        }
        // 换行优先；强标点优先于弱标点
        if hasNewline { return .newline }
        if sawStrong { return .strong }
        if sawWeak { return .weak }
        return .none
    }

    private static func isAllDigits(_ s: String) -> Bool {
        guard !s.isEmpty else { return false }
        return s.unicodeScalars.allSatisfy { CharacterSet.decimalDigits.contains($0) }
    }

    // MARK: - 单位权重（单位：0.01 unit）

    /// token 的 raw：CJK 汉字每字 1.0；其它非空白字符每个 0.55
    private static func tokenUnits(_ raw: String) -> Int {
        var total = 0
        for scalar in raw.unicodeScalars {
            if CharacterSet.whitespacesAndNewlines.contains(scalar) { continue }
            let v = scalar.value
            if (v >= 0x4E00 && v <= 0x9FFF) || (v >= 0x3400 && v <= 0x4DBF) {
                total += 100
            } else {
                total += 55
            }
        }
        return total
    }

    /// 意群内部间隙：纯空白 0；含非 ASCII 字符 1.0；只含 ASCII 标点 0.55
    private static func gapUnits(_ gap: String) -> Int {
        var hasNonWhitespace = false
        var hasNonASCII = false
        for scalar in gap.unicodeScalars {
            if CharacterSet.whitespacesAndNewlines.contains(scalar) { continue }
            hasNonWhitespace = true
            if scalar.value > 0x7F { hasNonASCII = true }
        }
        guard hasNonWhitespace else { return 0 }
        return hasNonASCII ? 100 : 55
    }

    // MARK: - 超长意群均衡切分

    /// 返回切出的各段起始 token 下标（不含本段首个 token）。
    private static func splitBoundaries(for segment: Segment, maxI: Int) -> [Int] {
        let weights = segment.weights
        let tokenCount = weights.count
        let total = segment.units
        guard tokenCount > 1, total > maxI else { return [] }

        // k = ceil(total / max)，整数版
        let k = (total + maxI - 1) / maxI
        guard k > 1 else { return [] }

        // prefix[m] = 段首到 token m 之前的累计 units
        var prefix = [Int](repeating: 0, count: tokenCount + 1)
        for i in 0..<tokenCount { prefix[i + 1] = prefix[i] + weights[i] }

        var boundaries: [Int] = []
        var prevB = 0
        var prevCum = 0
        for j in 1..<k {
            var bestB: Int?
            var bestCum = -1
            var bestMetric = Int.max

            if prevB + 1 < tokenCount {
                for b in (prevB + 1)..<tokenCount {
                    let cum = prefix[b]
                    // 本段长度 cum − prevCum ≤ max；否则后面更长的 cum 都不合法
                    if cum - prevCum > maxI { break }
                    // 剩余部分要能被剩下的 (k − j) 段装下
                    if total - cum > (k - j) * maxI { continue }

                    // |cum − (total·j/k + 0.5)| 的整数等价形式（乘以 2k，避免浮点）
                    let metric = abs(2 * k * cum - 2 * total * j - 100 * k)
                    if metric < bestMetric || (metric == bestMetric && cum > bestCum) {
                        bestMetric = metric
                        bestCum = cum
                        bestB = b
                    }
                }
            }

            if let b = bestB {
                prevB = b
                prevCum = prefix[b]
            }
            // 没有合法边界 → 沿用上一个边界（prevB 不变）
            boundaries.append(prevB)
        }

        // 去重（沿用上一个边界会重复），换成绝对 token 下标
        var starts: [Int] = []
        var last = 0
        for b in boundaries where b > last {
            starts.append(segment.startToken + b)
            last = b
        }
        return starts
    }
}
