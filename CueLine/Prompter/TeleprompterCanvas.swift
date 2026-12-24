import SwiftUI
import CueCore

/// 提词文本画布：按 LineBreaker 的行渲染，整体 offset 平移（无 ScrollView，杜绝跳变）。
/// 已读行淡灰、当前行高亮、未读行白色。
struct TeleprompterCanvas: View {
    let vm: PrompterViewModel

    var body: some View {
        let br = vm.breakResult
        let lh = vm.lineHeight
        VStack(alignment: .leading, spacing: 0) {
            if let br {
                ForEach(Array(br.lines.enumerated()), id: \.offset) { lineIndex, tokens in
                    Text(styledLineText(br: br, lineIndex: lineIndex, tokens: tokens))
                        .font(.system(size: vm.fontSize))
                        .lineSpacing(0)
                        .frame(height: lh, alignment: .leading)
                        .padding(.horizontal, 16)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: vm.contentHeight, alignment: .topLeading)
        .offset(y: -vm.scroller.offset)
    }

    /// 行文本着色：当前行黄色高亮（行内未读部分白色），已读行淡灰，未读行白色
    private func styledLineText(br: LineBreaker.Result, lineIndex: Int, tokens: [Int]) -> AttributedString {
        let raw = vm.scriptIndex.rawText as NSString
        let cursor = vm.engine.cursor
        let firstToken = tokens.first ?? 0
        let lastToken = tokens.last ?? 0
        let start = vm.scriptIndex.tokens[firstToken].utf16Range.lowerBound
        let end = vm.scriptIndex.tokens[lastToken].utf16Range.upperBound
        let text = raw.substring(with: NSRange(start..<end))

        let isReadLine = cursor > lastToken + 1
        let isCurrentLine = cursor > firstToken && cursor <= lastToken + 1

        var attr = AttributedString(text)
        attr.foregroundColor = isCurrentLine ? .yellow : (isReadLine ? Color(white: 0.55) : .white)
        if isCurrentLine {
            for token in tokens where token >= cursor {
                let t = vm.scriptIndex.tokens[token]
                let loc = t.utf16Range.lowerBound - start
                let len = t.utf16Range.upperBound - t.utf16Range.lowerBound
                if let r = Range(NSRange(location: loc, length: len), in: attr) {
                    attr[r].foregroundColor = .white
                }
            }
        }
        return attr
    }
}
