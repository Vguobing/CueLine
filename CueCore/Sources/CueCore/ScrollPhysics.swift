import Foundation
import CoreGraphics

/// Phase 1「丝滑引擎」的滚动物理（纯数学、无 UI 依赖、可单测）。
///
/// - 跟读目标 → `FollowSpring`（临界阻尼弹簧）平滑追，无过冲、速度连续
/// - 手动拖动 / 惯性 / 回弹由系统 `UIScrollView` 负责；这里只提供目标位置计算与夹取
public struct FollowSpring: Sendable {
    /// 当前滚动偏移
    public private(set) var offset: CGFloat
    /// 当前速度（pt/s）
    public private(set) var velocity: CGFloat
    /// 自然频率 ω（越大跟得越紧）。20 ≈ 0.1 秒内走完约 86% 距离
    public var omega: CGFloat

    public init(offset: CGFloat = 0, velocity: CGFloat = 0, omega: CGFloat = 20) {
        self.offset = offset
        self.velocity = velocity
        self.omega = omega
    }

    /// 直接落位（布局变化 / 初始化用），速度清零
    public mutating func reset(offset: CGFloat) {
        self.offset = offset
        self.velocity = 0
    }

    /// 只清速度（停止跟读等）
    public mutating func stop() {
        velocity = 0
    }

    /// 临界阻尼精确解前进一步（任意 dt 都稳定，不会数值爆炸）：
    ///   x(t) = (x0 + (v0 + ω x0) · t) · e^(−ω t)
    ///   v(t) = (v0 − ω (v0 + ω x0) · t) · e^(−ω t)
    /// 其中 x0 = offset − target。到达边界时夹取并清零朝外的速度。
    public mutating func step(to target: CGFloat, dt: TimeInterval, maxOffset: CGFloat) {
        let bound = max(0, maxOffset)
        let tgt = min(max(0, target), bound)
        guard dt > 0 else { return }
        let t = CGFloat(min(dt, 0.1))
        let w = max(1, omega)
        let x0 = offset - tgt
        let v0 = velocity
        let b = v0 + w * x0
        let e = exp(-w * t)
        offset = tgt + (x0 + b * t) * e
        velocity = (v0 - w * b * t) * e

        if offset < 0 {
            offset = 0
            if velocity < 0 { velocity = 0 }
        } else if offset > bound {
            offset = bound
            if velocity > 0 { velocity = 0 }
        }
        // 收敛判定：贴到目标且无速度 → 精确落位
        if abs(offset - tgt) < 0.05 && abs(velocity) < 0.5 {
            offset = tgt
            velocity = 0
        }
    }

    /// 是否已收敛到目标附近
    public func isSettled(at target: CGFloat, epsilon: CGFloat = 0.5) -> Bool {
        abs(offset - target) < epsilon && abs(velocity) < 2
    }
}

/// 滚动目标位置计算：连续跟读目标 / 锚点对齐 / 偏移反推行号。
public enum ScrollTarget {

    public static func clamp(_ offset: CGFloat, maxOffset: CGFloat) -> CGFloat {
        min(max(0, offset), max(0, maxOffset))
    }

    /// 连续目标：当前行号 + 行内进度（0…1）→ 滚动偏移。
    /// 游标在行内每前进一个字进度就多一点、滚动目标连续前移（不再一行一跳）。
    /// 行顶对齐锚点：progress = 0 时结果同 `anchorOffset`。
    public static func continuousOffset(
        line: Int,
        progress: CGFloat,
        lineHeight: CGFloat,
        anchorY: CGFloat,
        maxOffset: CGFloat
    ) -> CGFloat {
        let p = min(max(0, progress), 1)
        let raw = (CGFloat(max(0, line)) + p) * lineHeight - anchorY
        return clamp(raw, maxOffset: maxOffset)
    }

    /// 某一行行顶对齐锚点时的偏移（离散目标：跳转 / 拖动松手吸附用）
    public static func anchorOffset(
        line: Int,
        lineHeight: CGFloat,
        anchorY: CGFloat,
        maxOffset: CGFloat
    ) -> CGFloat {
        continuousOffset(line: line, progress: 0, lineHeight: lineHeight, anchorY: anchorY, maxOffset: maxOffset)
    }

    /// 滚动偏移 → 锚点位置对应的行号（用于手动滚动结束后游标接管）
    public static func anchorLine(
        offset: CGFloat,
        anchorY: CGFloat,
        lineHeight: CGFloat,
        lineCount: Int
    ) -> Int {
        guard lineHeight > 0, lineCount > 0 else { return 0 }
        let raw = (offset + anchorY) / lineHeight
        return max(0, min(Int(raw + 0.0001), lineCount - 1))
    }
}
