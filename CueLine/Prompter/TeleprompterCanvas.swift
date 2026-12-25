import SwiftUI
import CueCore

/// 提词浮窗内的文字画布。
/// 对标 QCam：未跟读时显示米金色锚点行高亮；跟读激活后隐藏高亮、纯滚动；
/// 读过的行变灰，视觉重心始终在浮窗中部。
struct TeleprompterCanvas: View {
    let vm: PrompterViewModel

    // QCam 同款米金色锚点条
    private static let anchorColor = Color(red: 0.85, green: 0.73, blue: 0.55)

    var body: some View {
        let br = vm.breakResult
        let lh = vm.lineHeight
        let cursorLine = vm.lineOfCursor
        let showAnchor = !vm.isRunning
        // 窗口起点：滚动偏移对应的行号往前放宽 10 行（锚点 readLineOffset 之上）
        let first = max(0, Int((vm.scrollOffset - vm.readLineOffset()) / lh) - 10)

        ZStack(alignment: .topLeading) {
            // 锚点条（未跟读时米金色）/ 跟读中淡白微亮条——固定停在 readLineOffset 锚点
            if br != nil {
                RoundedRectangle(cornerRadius: 8)
                    .fill(showAnchor ? Self.anchorColor.opacity(0.85) : Color.white.opacity(0.12))
                    .frame(height: lh * 0.72)
                    .padding(.horizontal, 4)
                    .offset(y: vm.readLineOffset() + CGFloat(cursorLine) * lh + lh * 0.14 - vm.scrollOffset)
            }
            // 窗口化渲染：只绘制可视区 ±10 行，长稿不卡顿（P0-2）
            VStack(alignment: .leading, spacing: 0) {
                if let br, !br.lines.isEmpty {
                    let visibleHeight = vm.panelSize.height - 16 - 8 // 与实际画布高度一致（底部留薄边距）
                    let last = min(br.lines.count - 1,
                                   Int((vm.scrollOffset - vm.readLineOffset() + visibleHeight) / lh) + 10)
                    ForEach(first...last, id: \.self) { lineIndex in
                        Text(styledLineText(br: br, lineIndex: lineIndex, tokens: br.lines[lineIndex],
                                            lineIsAnchor: showAnchor && lineIndex == cursorLine))
                            .font(.system(size: vm.fontSize, weight: .semibold))
                            .lineSpacing(0)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85) // 超宽时轻微缩字兜底，绝不横向溢出
                            .frame(height: lh, alignment: .leading)
                            .padding(.horizontal, 12)
                    }
                }
            }
            // 锚定：窗口切片锚到绝对行位置（first × 行高）+ 顶部留白 readLineOffset
            .offset(y: vm.readLineOffset() + CGFloat(first) * lh - vm.scrollOffset)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("cueCanvas")
        #if DEBUG
        .accessibilityLabel("offset-\(Int(vm.scrollOffset)) cursor-\(vm.engine.cursor) run-\(vm.isRunning) mode-\(vm.mode.rawValue)") // UI 测试探针
        #endif
    }

    /// 行文本着色：锚点行深色字压米金底；跟读中全白；已读行灰
    private func styledLineText(br: LineBreaker.Result, lineIndex: Int, tokens: [Int],
                                lineIsAnchor: Bool) -> AttributedString {
        let raw = vm.scriptIndex.rawText as NSString
        let cursor = vm.engine.cursor
        let firstToken = tokens.first ?? 0
        let lastToken = tokens.last ?? 0
        let start = vm.scriptIndex.tokens[firstToken].utf16Range.lowerBound
        let end = vm.scriptIndex.tokens[lastToken].utf16Range.upperBound
        let text = raw.substring(with: NSRange(start..<end))

        let isReadLine = vm.isRunning && cursor > lastToken + 1

        var attr = AttributedString(text)
        if lineIsAnchor {
            attr.foregroundColor = Color.black
        } else {
            attr.foregroundColor = isReadLine ? Color(white: 0.66) : .white
        }
        return attr
    }
}
