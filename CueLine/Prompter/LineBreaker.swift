import UIKit
import CueCore

/// 手动换行器：按测量的 token 宽度把稿件折成屏幕行，
/// 输出「token 索引 → 行号」映射，滚动目标由此精确计算（无 TextKit 依赖）。
/// 宽度估算必须包含 token 之间的标点间隙，否则行会被系统截断成「…」。
struct LineBreaker {
    struct Result {
        /// 每行的 token 索引列表
        let lines: [[Int]]
        /// 每行的显示文本（含 token 间的标点，取自原文）
        let lineTexts: [String]
        /// token 索引 → 行号
        let lineOfToken: [Int]
    }

    static func breakLines(script: ScriptIndex, font: UIFont, maxWidth: CGFloat) -> Result {
        let raw = script.rawText as NSString
        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        let usable = maxWidth - 4 // 安全边距，防四舍五入溢出

        var tokenWidths: [CGFloat] = []
        tokenWidths.reserveCapacity(script.tokens.count)
        for t in script.tokens {
            tokenWidths.append(max((t.raw as NSString).size(withAttributes: attrs).width, 1))
        }
        // token i 与前一个 token 之间的原文间隙（通常是标点）宽度 + 是否含换行符
        var gapWidths: [CGFloat] = Array(repeating: 0, count: script.tokens.count)
        var gapHasNewline: [Bool] = Array(repeating: false, count: script.tokens.count)
        for (i, t) in script.tokens.enumerated() {
            let gapStart = i == 0 ? 0 : script.tokens[i - 1].utf16Range.upperBound
            let gapEnd = t.utf16Range.lowerBound
            if gapEnd > gapStart {
                let gap = raw.substring(with: NSRange(gapStart..<gapEnd))
                gapWidths[i] = (gap as NSString).size(withAttributes: attrs).width
                gapHasNewline[i] = gap.contains("\n") || gap.contains("\r")
            }
        }

        var lines: [[Int]] = []
        var lineOfToken = [Int](repeating: 0, count: script.tokens.count)
        var current: [Int] = []
        var currentWidth: CGFloat = 0

        func flush() {
            if !current.isEmpty { lines.append(current) }
            current = []
            currentWidth = 0
        }

        for (i, _) in script.tokens.enumerated() {
            // 用户手打的换行符：强制换行，保留原始排版（否则挤成一坨）
            if gapHasNewline[i], !current.isEmpty {
                flush()
            }
            let add = gapWidths[i] + tokenWidths[i]
            if currentWidth + add > usable, !current.isEmpty {
                flush()
            }
            current.append(i)
            lineOfToken[i] = lines.count
            currentWidth += add
        }
        flush()

        var lineTexts: [String] = []
        lineTexts.reserveCapacity(lines.count)
        for line in lines {
            guard let first = line.first, let last = line.last else { lineTexts.append(""); continue }
            let start = script.tokens[first].utf16Range.lowerBound
            let end = script.tokens[last].utf16Range.upperBound
            lineTexts.append(raw.substring(with: NSRange(start..<end)))
        }
        return Result(lines: lines, lineTexts: lineTexts, lineOfToken: lineOfToken)
    }
}
