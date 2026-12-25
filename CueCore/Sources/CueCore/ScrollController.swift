import Foundation
import CoreGraphics

/// 平滑滚动控制器：纯时间积分数学，无 UI 依赖，可单元测试（PRD 2.2 第 6 层）。
/// 视图层每帧喂入 tick 时间与目标位置，控制器返回平滑推进。
///
/// 移植自 lelanddutcher/open-prompter 的 AutoScroller（MIT License），
/// 按 READ/FEATHER 双线手感做了参数化：
///  - READ 线 = 当前应读位置（屏幕上固定）
///  - FEATHER 区 = READ 线下方的缓冲带，宽度决定「跟多紧」
public final class ScrollController {
    private var lastTick: Date?
    public private(set) var offset: CGFloat = 0
    public private(set) var didReachEnd: Bool = false

    /// 语音跟读速度状态（跨 tick 保持，低通滤波连续性）
    private var voiceVelocity: CGFloat = 0
    /// 目标自身速度估计（用户朗读节奏 pt/s），仅目标变化时采样
    private var lastTargetForVelocity: CGFloat?
    private var lastTargetTimeForVelocity: TimeInterval = 0
    private var targetVelocity: CGFloat = 0
    private var voiceTimeAccumulator: TimeInterval = 0

    /// 用户手指按住稿件期间为 true：自动滚动暂停，手指接管 offset
    public private(set) var isHeldByUser: Bool = false

    public init() {}

    // MARK: - 匀速滚动模式

    /// 时间积分：返回距上次 tick 应推进的点数
    public func advance(now: Date, speed: Double) -> CGFloat {
        guard !isHeldByUser else { lastTick = nil; return 0 }
        defer { lastTick = now }
        guard let last = lastTick else { return 0 }
        let dt = now.timeIntervalSince(last)
        guard dt > 0, dt < 1.0 else { return 0 } // 时钟跳变 / 后台恢复保护
        return CGFloat(max(0, speed) * dt)
    }

    /// 把增量累加到 offset 并夹在内容边界内
    public func apply(delta: CGFloat, maxOffset: CGFloat) {
        offset += delta
        if offset < 0 {
            offset = 0
        } else if offset >= maxOffset {
            offset = maxOffset
            didReachEnd = true
        }
    }

    /// 手动 seek（跳转 / 拖动）
    public func seek(to newOffset: CGFloat, maxOffset: CGFloat) {
        offset = min(max(0, newOffset), maxOffset)
        didReachEnd = offset >= maxOffset
        lastTick = nil
    }

    public func beginUserHold() {
        isHeldByUser = true
        lastTick = nil
    }

    public func endUserHold() {
        isHeldByUser = false
        lastTick = nil
    }

    public func reset() {
        lastTick = nil
        offset = 0
        didReachEnd = false
        isHeldByUser = false
        resetVoiceVelocity()
    }

    // MARK: - 语音跟读模式

    /// 语音滞后追赶地板（纯函数，便于测试）：
    /// 滞后超过 READ 线与屏幕中线的中点后线性加力，最高 60% maxVelocity
    nonisolated public static func catchUpFloor(
        lag: CGFloat, readY: CGFloat, viewportHeight: CGFloat, maxVelocity: CGFloat
    ) -> CGFloat {
        guard viewportHeight > 0 else { return 0 }
        let halfway = max(0, viewportHeight * 0.5 - readY)
        guard lag > halfway else { return 0 }
        let urgency = min(1, (lag - halfway) / (viewportHeight * 0.25))
        return maxVelocity * 0.6 * urgency
    }

    /// 语音跟读逐帧推进：比例控制器 + 低通滤波 + 朗读节奏动量。
    /// 手感像匀速滚动而非一串追赶跳动；目标长跳（识别间隔 500ms）也平滑。
    ///
    /// - `target`: 游标应处的滚动 offset
    /// - `featherFraction`: FEATHER 区高度占视口比例 [0,1]，小=紧贴、大=平滑惯性
    /// - `maxVelocity`: 速度上限 pt/s
    public func voiceTrackingTick(
        target: CGFloat,
        dt: TimeInterval,
        maxOffset: CGFloat,
        featherFraction: CGFloat = 0.13,
        maxVelocity: CGFloat = 200,
        minVelocity: CGFloat = 0
    ) {
        // 用户手指按住期间：手指拥有 offset，控制器绝不动它（否则每帧覆盖回目标，拖动/按钮全部失效）
        guard !isHeldByUser else { lastTick = nil; return }
        let clampedTarget = min(max(0, target), maxOffset)
        let distance = clampedTarget - offset

        // 极小 feather：直接贴合目标（用户要求「近即时」跟随时）
        if featherFraction <= 0.06 {
            offset = clampedTarget
            voiceVelocity = 0
            lastTargetForVelocity = nil
            lastTargetTimeForVelocity = 0
            targetVelocity = 0
            voiceTimeAccumulator = 0
            if offset >= maxOffset { didReachEnd = true }
            return
        }

        // 估计目标自身速度（朗读节奏）：仅目标变化时采样，避免逐帧衰减为零
        voiceTimeAccumulator += dt
        let now = voiceTimeAccumulator
        if let lastT = lastTargetForVelocity {
            let delta = clampedTarget - lastT
            if abs(delta) > 0.5 {
                let elapsed = now - lastTargetTimeForVelocity
                if elapsed > 0.001 {
                    let estimate = delta / CGFloat(elapsed)
                    targetVelocity = targetVelocity * 0.6 + estimate * 0.4
                }
                lastTargetForVelocity = clampedTarget
                lastTargetTimeForVelocity = now
            }
        } else {
            lastTargetForVelocity = clampedTarget
            lastTargetTimeForVelocity = now
        }

        // feather → (增益, 低通系数, 动量权重) 映射
        let f = max(0.05, min(0.5, featherFraction))
        let normalized = (f - 0.05) / (0.5 - 0.05)
        let gain: CGFloat = 0.9 - normalized * 0.5
        let velocityAlpha: CGFloat = 0.15 - normalized * 0.13
        let momentumWeight = normalized

        // 动量衰减：句间停顿时不至于继续滑行（约 0.43s 半衰期）
        let perSecondDecay: CGFloat = 0.20
        let frameDecay = pow(perSecondDecay, CGFloat(dt))
        targetVelocity *= frameDecay

        // 动量分量直接作用于 offset（帧 1 响应）；位置校正分量走低通（消抖）
        let momentumComponent = targetVelocity * momentumWeight
        let pVelocity = distance * gain
        voiceVelocity = voiceVelocity * (1 - velocityAlpha)
                      + pVelocity * velocityAlpha
        var combinedVel = max(-maxVelocity, min(maxVelocity, momentumComponent + voiceVelocity))

        // 追赶地板：滞后过大时帧 1 起加力，但不越过目标（防振荡）
        if minVelocity > 0, distance > minVelocity * CGFloat(dt) {
            combinedVel = max(combinedVel, min(minVelocity, maxVelocity))
        }

        let proposed = offset + combinedVel * CGFloat(dt)
        offset = min(maxOffset, max(0, proposed))

        // 基本到位且无牵引时收敛（动量也要可忽略，避免滑行中突然归零）
        if abs(distance) < 0.5 && abs(voiceVelocity) < 2 && abs(momentumComponent) < 2 {
            offset = clampedTarget
            voiceVelocity = 0
            targetVelocity = 0
        }
        if offset >= maxOffset { didReachEnd = true }
    }

    /// 停止语音跟读时清零速度状态，避免旧节奏残留
    public func resetVoiceVelocity() {
        voiceVelocity = 0
        lastTargetForVelocity = nil
        lastTargetTimeForVelocity = 0
        targetVelocity = 0
        voiceTimeAccumulator = 0
    }
}
