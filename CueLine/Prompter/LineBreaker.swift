import UIKit
import CueCore

/// 手动换行器：按测量的 token 宽度把稿件折成屏幕行，
/// 输出「token 索引 → 行号」映射，滚动目标由此精确计算（无 TextKit 依赖）。
/// 中文按字断行、英文单词保持完整。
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
        var tokenWidths: [CGFloat] = []
        tokenWidths.reserveCapacity(script.tokens.count)
        for t in script.tokens {
            let w = (t.raw as NSString).size(withAttributes: attrs).width
            tokenWidths.append(max(w, 1))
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
            let w = tokenWidths[i]
            if currentWidth + w > maxWidth, !current.isEmpty {
                flush()
            }
            current.append(i)
            lineOfToken[i] = lines.count
            currentWidth += w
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
