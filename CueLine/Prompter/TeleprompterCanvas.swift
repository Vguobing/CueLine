import SwiftUI
import CueCore

/// 提词浮窗内的文字画布：行渲染 + 当前行黄色高亮（QCam 同款视觉锚）。
/// 整体 offset 平移（无 ScrollView，杜绝跳变）。
struct TeleprompterCanvas: View {
    let vm: PrompterViewModel

    var body: some View {
        let br = vm.breakResult
        let lh = vm.lineHeight
        let cursorLine = vm.lineOfCursor

        ZStack(alignment: .topLeading) {
            // 当前行高亮条（随内容一起滚动）
            if br != nil {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.yellow.opacity(0.82))
                    .frame(height: lh)
                    .padding(.horizontal, 6)
                    .offset(y: CGFloat(cursorLine) * lh - vm.scroller.offset)
            }
            VStack(alignment: .leading, spacing: 0) {
                if let br {
                    ForEach(Array(br.lines.enumerated()), id: \.offset) { lineIndex, tokens in
                        Text(styledLineText(br: br, lineIndex: lineIndex, tokens: tokens,
                                            isCurrentLine: lineIndex == cursorLine))
                            .font(.system(size: vm.fontSize, weight: .semibold))
                            .lineSpacing(0)
                            .frame(height: lh, alignment: .leading)
                            .padding(.horizontal, 10)
                    }
                }
            }
            .offset(y: -vm.scroller.offset)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// 行文本着色：当前行深色字压黄底；已读行淡灰；未读行白
    private func styledLineText(br: LineBreaker.Result, lineIndex: Int, tokens: [Int],
                                isCurrentLine: Bool) -> AttributedString {
        let raw = vm.scriptIndex.rawText as NSString
        let cursor = vm.engine.cursor
        let firstToken = tokens.first ?? 0
        let lastToken = tokens.last ?? 0
        let start = vm.scriptIndex.tokens[firstToken].utf16Range.lowerBound
        let end = vm.scriptIndex.tokens[lastToken].utf16Range.upperBound
        let text = raw.substring(with: NSRange(start..<end))

        let isReadLine = cursor > lastToken + 1

        var attr = AttributedString(text)
        if isCurrentLine {
            attr.foregroundColor = Color.black
        } else {
            attr.foregroundColor = isReadLine ? Color(white: 0.62) : .white
        }
        return attr
    }
}
