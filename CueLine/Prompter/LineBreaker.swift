import UIKit
import CueCore

/// 断行器：把稿件折成屏幕行，输出「token 索引 → 行号」映射，滚动目标由此精确计算（无 TextKit 依赖）。
/// - 宽度兜底：按测量的 token 宽度折行；宽度估算必须包含 token 之间的标点间隙，否则行会被系统截断成「…」。
/// - 智能自动断行（待办 2，`smartBreak: true`）：先按标点「气口」切意群（CueCore.SmartLineBreak），
///   每意群约 7–11 字一行；超长句均衡切分；再叠加宽度兜底（字号调大放不下时照常折行）。
///   只影响显示排版，不改稿件原文。
struct LineBreaker {
    struct Result {
        /// 每行的 token 索引列表
        let lines: [[Int]]
        /// 每行的显示文本（含 token 间的标点，取自原文）
        let lineTexts: [String]
        /// token 索引 → 行号
        let lineOfToken: [Int]
    }

    static func breakLines(script: ScriptIndex, font: UIFont, maxWidth: CGFloat, smartBreak: Bool = false) -> Result {
        let raw = script.rawText as NSString
        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        let usable = maxWidth - 4 // 安全边距，防四舍五入溢出

        // 智能自动断行：标点气口 + 超长意群均衡切分 → 需要「在该 token 之前换行」的下标集合
        let smartBreaks: Set<Int> = smartBreak
            ? SmartLineBreak.breakBeforeTokenIndices(rawText: script.rawText, tokens: script.tokens)
            : []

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
                // 按 Unicode 标量判换行：Swift 里 "\r\n" 是单个 Character，contains("\n") 会漏掉 CRLF 手打换行
                gapHasNewline[i] = gap.unicodeScalars.contains { $0 == "\n" || $0 == "\r" }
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
            } else if smartBreaks.contains(i), !current.isEmpty {
                // 智能断行断点（标点气口 / 超长句均衡切分）：强制换行
                flush()
            }
            // 行首 token 之前的间隙（标点）既不在本行显示文本里（lineTexts 从 token 起取），也不该占本行宽度
            var add = (current.isEmpty ? 0 : gapWidths[i]) + tokenWidths[i]
            if currentWidth + add > usable, !current.isEmpty {
                flush()
                add = tokenWidths[i] // 换行后本 token 成了行首：前导标点间隙同样不计宽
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
