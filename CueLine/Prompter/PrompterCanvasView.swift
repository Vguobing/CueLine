import SwiftUI
import UIKit
import CoreText

/// 文字对齐方式（显示设置面板「左 / 中 / 右」）
enum TextAlign: String, CaseIterable, Identifiable {
    case left = "left"
    case center = "center"
    case right = "right"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .left: return "左"
        case .center: return "中"
        case .right: return "右"
        }
    }
}

/// 提词画布（Phase 1 丝滑引擎 + 审计修复）：
/// - `UIScrollView` 原生跟手拖动 + 惯性 + 回弹（无 8pt 死区、松手不瞬移）
/// - CoreText 直接绘制视口内的可见行（CTLine 缓存；绘制层 = 视口大小，钉在视口上随滚动重绘——
///   不再为整篇稿件分配整层位图，长稿内存恒定）
/// - CAGradientLayer 渐变遮罩：上下双向渐隐（挂在绘制层上，不随滚动/布局漂移）
/// - 跟读/吸附的逐帧位移由 `PrompterViewModel` 的 CADisplayLink 驱动（60/120Hz）
@MainActor
final class PrompterCanvasView: UIScrollView, UIScrollViewDelegate {

    /// 一次渲染所需的全部状态（VM 按「签名变化」推送，不是每帧推）
    struct RenderState: Equatable {
        var lineTexts: [String]
        var font: UIFont
        var lineHeight: CGFloat
        var cursorLine: Int
        var showBar: Bool
        /// 行号 < readBoundary 视为已读（灰色）
        var readBoundary: Int
        /// 文字左右内边距（pt）——显示设置面板「边距」
        var textInsetX: CGFloat = 12
        /// 文字对齐——显示设置面板「左/中/右」
        var textAlign: TextAlign = .left
        /// 内容顶部留白（pt）：第一行也停在锚点位置，不贴框顶（待办 1「文字不顶顶」）
        var contentTopPad: CGFloat = 0
        /// 内容底部留白（pt）：最后一行也能停在锚点位置
        var contentBottomPad: CGFloat = 0
    }

    // 回调给 ViewModel
    var onUserInteractionBegan: (() -> Void)?
    var onUserScrollSettled: ((CGFloat) -> Void)?
    var onOffsetChanged: ((CGFloat) -> Void)?

    private let canvas = CanvasContentView()
    private let fadeMask = CAGradientLayer()
    private var contentLineCount = 0
    private var contentLineHeight: CGFloat = 44
    private var contentTopPad: CGFloat = 0
    private var contentBottomPad: CGFloat = 0

    /// 用户手指是否正在控制滚动（拖动 / 惯性滑行中 / 手指按着）。
    /// 直接读 UIScrollView 自带状态：不会被「拖到一半进后台/系统手势打断」的缺失回调卡死。
    var isUserInteracting: Bool { isDragging || isDecelerating || isTracking }

    override init(frame: CGRect) {
        super.init(frame: frame)
        configure()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func configure() {
        backgroundColor = .clear
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        bounces = true
        alwaysBounceVertical = true
        alwaysBounceHorizontal = false
        scrollsToTop = false
        contentInsetAdjustmentBehavior = .never
        isDirectionalLockEnabled = true
        delegate = self
        addSubview(canvas)

        // 上下双向渐隐（顶部 7.5%，底部 20%）：挂在绘制层上（绘制层 = 视口大小、本地 bounds 不滚动），
        // 不挂在滚动视图层上——滚动视图的 bounds.origin 随 contentOffset 变化，mask 会跟着漂移
        fadeMask.startPoint = CGPoint(x: 0, y: 0)
        fadeMask.endPoint = CGPoint(x: 0, y: 1)
        fadeMask.colors = [
            UIColor.clear.cgColor,
            UIColor.black.cgColor,
            UIColor.black.cgColor,
            UIColor.clear.cgColor,
        ]
        fadeMask.locations = [0.0, 0.075, 0.80, 1.0]
        canvas.layer.mask = fadeMask

        #if DEBUG
        // DEBUG 构建把画布暴露成无障碍元素，UI 测试经 cueCanvas 读探针 label；
        // Release 不设，避免 VoiceOver 只读到一个调试串
        isAccessibilityElement = true
        #endif
        accessibilityIdentifier = "cueCanvas"
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutContent()
        positionCanvas()
    }

    /// 内容尺寸 = 顶留白 + 整篇稿件高度 + 底留白（只决定可滚动范围，不再给绘制层分配整层位图）
    private func layoutContent() {
        let width = max(bounds.width, 1)
        let textHeight = contentTopPad + CGFloat(contentLineCount) * contentLineHeight + contentBottomPad
        let height = max(textHeight, 1)
        let size = CGSize(width: width, height: height)
        if contentSize != size { contentSize = size }
    }

    /// 绘制层只做「视口大小」，并跟随 contentOffset 钉在视口上（子视图随内容滚动 → 用位移抵消）
    private func positionCanvas() {
        let width = max(bounds.width, 1)
        let height = max(bounds.height, 1)
        let offset = contentOffset.y
        let target = CGRect(x: 0, y: offset, width: width, height: height)
        if canvas.frame != target {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            canvas.frame = target
            fadeMask.frame = CGRect(x: 0, y: 0, width: width, height: height)
            CATransaction.commit()
        }
        if abs(canvas.visibleOffset - offset) > 0.01 {
            canvas.visibleOffset = offset
            canvas.setNeedsDisplay()
        }
    }

    /// VM 推送渲染状态（行文本 / 字号 / 行高 / 游标行 / 高亮条显隐 / 已读分界 / 边距 / 对齐）
    func apply(_ state: RenderState) {
        let layoutChanged = canvas.state == nil
            || canvas.state?.lineTexts != state.lineTexts
            || canvas.state?.font != state.font
            || canvas.state?.lineHeight != state.lineHeight
            || canvas.state?.textInsetX != state.textInsetX
            || canvas.state?.textAlign != state.textAlign
            || canvas.state?.contentTopPad != state.contentTopPad
            || canvas.state?.contentBottomPad != state.contentBottomPad
        contentLineCount = state.lineTexts.count
        contentLineHeight = state.lineHeight
        contentTopPad = state.contentTopPad
        contentBottomPad = state.contentBottomPad
        if layoutChanged {
            layoutContent()
            positionCanvas()
        }
        canvas.update(state: state)
        if layoutChanged { setNeedsLayout() }
    }

    /// 物理引擎落位（跟读动画 / 跳转吸附）。仅当偏移真的不同才写，避免无谓重绘。
    func setOffset(_ offset: CGFloat) {
        if abs(contentOffset.y - offset) > 0.01 {
            setContentOffset(CGPoint(x: 0, y: offset), animated: false)
        }
    }

    // MARK: - UIScrollViewDelegate

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        onUserInteractionBegan?()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        positionCanvas()
        onOffsetChanged?(scrollView.contentOffset.y)
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate {
            onUserScrollSettled?(scrollView.contentOffset.y)
        }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        onUserScrollSettled?(scrollView.contentOffset.y)
    }
}

// MARK: - 视口绘制层（CoreText，只画可见行）

/// 视口大小的绘制层：内容坐标 → 视口本地坐标 = 内容 y − visibleOffset。
/// 白（未读）/ 灰（已读）/ 黑（阅读行压米金底）+ 米金锚点条。
private final class CanvasContentView: UIView {
    var state: PrompterCanvasView.RenderState?
    /// 视口在稿件内容里的纵向偏移（= scrollView.contentOffset.y）
    var visibleOffset: CGFloat = 0
    private var cache: [Int: [Int: CTLine]] = [:]   // 行号 → 颜色变体(0白 1灰 2黑) → CTLine
    private var ctFont: CTFont?
    private static let anchorColor = UIColor(red: 0.85, green: 0.73, blue: 0.55, alpha: 0.85)
    private static let readColor = UIColor(white: 0.66, alpha: 1)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        clipsToBounds = true
        contentMode = .redraw
        isUserInteractionEnabled = false
        layer.allowsEdgeAntialiasing = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(state: PrompterCanvasView.RenderState) {
        let old = self.state
        let layoutChanged = old == nil
            || old?.lineTexts != state.lineTexts
            || old?.font != state.font
            || old?.lineHeight != state.lineHeight
            || old?.textInsetX != state.textInsetX
            || old?.textAlign != state.textAlign
            || old?.contentTopPad != state.contentTopPad
            || old?.contentBottomPad != state.contentBottomPad
        self.state = state
        if layoutChanged {
            cache.removeAll(keepingCapacity: true)
            ctFont = CTFontCreateWithName(state.font.fontName as CFString, state.font.pointSize, nil)
            setNeedsDisplay()
            return
        }
        guard let old else { return }
        // 只标脏真正变化的行（阅读行 / 已读分界），不再每次整屏重绘
        if old.cursorLine != state.cursorLine || old.showBar != state.showBar {
            markLines([old.cursorLine, state.cursorLine])
        }
        if old.readBoundary != state.readBoundary {
            if abs(old.readBoundary - state.readBoundary) > 2 {
                setNeedsDisplay()
            } else {
                markLines([old.readBoundary - 1, old.readBoundary, state.readBoundary - 1, state.readBoundary])
            }
        }
    }

    /// 标记某几行（视口本地坐标）为脏
    private func markLines(_ lines: [Int]) {
        guard let state, state.lineHeight > 0 else { return }
        let lh = state.lineHeight
        for idx in lines where idx >= 0 && idx < state.lineTexts.count {
            let y = state.contentTopPad + CGFloat(idx) * lh - visibleOffset
            setNeedsDisplay(CGRect(x: 0, y: y, width: bounds.width, height: lh))
        }
    }

    private func line(at index: Int, variant: Int) -> CTLine? {
        if let cached = cache[index]?[variant] { return cached }
        guard let state, index >= 0, index < state.lineTexts.count, let ctFont else { return nil }
        let color: UIColor
        switch variant {
        case 2: color = .black
        case 1: color = Self.readColor
        default: color = .white
        }
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): ctFont,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color.cgColor,
        ]
        let attr = NSAttributedString(string: state.lineTexts[index], attributes: attrs)
        let line = CTLineCreateWithAttributedString(attr)
        cache[index, default: [:]][variant] = line
        return line
    }

    /// 某行的排版宽度（pt）
    private func typographicWidth(at index: Int, variant: Int) -> CGFloat {
        guard let line = line(at: index, variant: variant) else { return 0 }
        return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    }

    override func draw(_ rect: CGRect) {
        guard let state, let ctx = UIGraphicsGetCurrentContext(),
              !state.lineTexts.isEmpty, state.lineHeight > 0 else { return }
        let lh = state.lineHeight
        let offset = visibleOffset
        let viewHeight = bounds.height
        let topPad = state.contentTopPad   // 顶部留白：第 i 行内容 y = topPad + i*lh（待办 1）
        // 边距：显示设置面板「边距」→ 左右内边距（pt）
        let inset = max(2, state.textInsetX)
        let textArea = max(1, bounds.width - inset * 2)
        // 与 LineBreaker 的 4pt 安全边距同口径：折行已排在 textArea−4 内，画布不再误触发缩字兜底
        let available = max(1, textArea - 4)

        // ① 米金锚点条（等待/未跟读时压在当前行；宽度贴合该行文字，随对齐方式移动）
        if state.showBar, state.cursorLine >= 0, state.cursorLine < state.lineTexts.count {
            let textWidth = min(available, typographicWidth(at: state.cursorLine, variant: 2))
            let barWidth = min(bounds.width - 4, max(24, textWidth + 16))
            let rawBarX: CGFloat
            switch state.textAlign {
            case .left: rawBarX = inset - 8
            case .center: rawBarX = (bounds.width - barWidth) / 2
            case .right: rawBarX = bounds.width - inset + 8 - barWidth
            }
            let barX = max(2, min(bounds.width - 2 - barWidth, rawBarX))
            let barRect = CGRect(
                x: barX,
                y: topPad + CGFloat(state.cursorLine) * lh - offset + lh * 0.14,
                width: barWidth,
                height: lh * 0.72
            )
            if barRect.intersects(bounds) {
                Self.anchorColor.setFill()
                UIBezierPath(roundedRect: barRect, cornerRadius: 8).fill()
            }
        }

        // ② 只画可见行（rect 为视口本地坐标，±1 行余量；先减去顶部留白再换算行号）
        let first = max(0, Int((offset + rect.minY - topPad) / lh) - 1)
        let last = min(state.lineTexts.count - 1, Int((offset + rect.maxY - topPad) / lh) + 1)
        guard first <= last else { return }

        let ascent = state.font.ascender
        let descent = -state.font.descender

        // UIKit 画布 y 轴朝下，CoreText 按 y 轴朝上画字——不翻转换坐标系字会上下颠倒。
        // 把当前 CTM 翻成 CoreText 原生坐标系（y 朝上）：
        // 本地顶向下坐标 (x, y) ↔ 翻转后坐标 (x, bounds.height - y)
        ctx.saveGState()
        ctx.textMatrix = .identity
        ctx.translateBy(x: 0, y: viewHeight)
        ctx.scaleBy(x: 1, y: -1)

        for i in first...last {
            let variant: Int
            if state.showBar && i == state.cursorLine {
                variant = 2
            } else if i < state.readBoundary {
                variant = 1
            } else {
                variant = 0
            }
            guard let line = line(at: i, variant: variant) else { continue }
            let baselineTopDown = topPad + CGFloat(i) * lh - offset + (lh - (ascent + descent)) / 2 + ascent
            let baseline = viewHeight - baselineTopDown
            let lineWidth = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))

            // 超宽行轻微缩字兜底（对齐旧 SwiftUI minimumScaleFactor 0.85）
            let scale: CGFloat = lineWidth > available ? max(0.85, available / lineWidth) : 1
            let drawWidth = lineWidth * scale
            // 对齐：左 / 中 / 右（都限制在 inset...bounds.width - inset 的文本区内）
            let x: CGFloat
            switch state.textAlign {
            case .left: x = inset
            case .center: x = inset + (textArea - drawWidth) / 2
            case .right: x = inset + textArea - drawWidth
            }
            ctx.saveGState()
            ctx.translateBy(x: x, y: baseline)
            ctx.scaleBy(x: scale, y: scale)
            ctx.textPosition = .zero
            CTLineDraw(line, ctx)
            ctx.restoreGState()
        }
        ctx.restoreGState()
    }
}

// MARK: - SwiftUI 包装

/// SwiftUI 包装：提词画布（状态由 VM 的显示链接主动推送，updateUIView 只确保重挂后接线）
struct PrompterCanvasRepresentable: UIViewRepresentable {
    let vm: PrompterViewModel

    func makeUIView(context: Context) -> PrompterCanvasView {
        let view = PrompterCanvasView()
        vm.attachCanvas(view)
        return view
    }

    func updateUIView(_ uiView: PrompterCanvasView, context: Context) {
        // 普通界面 ↔ 提词台模式切换后 UIKit 视图会重建：确保 VM 的逐帧推进仍接到当前画布
        vm.ensureCanvasAttached(uiView)
    }
}
