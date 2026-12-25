import Foundation

// MARK: - 跟读状态

public enum FollowState: String, Sendable {
    case following = "跟随中"
    case waiting = "等待中"
    case lost = "待重锚定"
    case finished = "已读完"
}

// MARK: - 调参（PRD 3.1 对齐参数：窗口大小 / 置信阈值 / 等待时长 / 重锚定灵敏度）

public struct TuningParams: Sendable {
    public var windowSize: Int = 20                // 前向搜索窗口（覆盖短即兴段，配合匹配数门槛防误跳）
    public var backtrack: Int = 8                  // 允许的小幅回退纠错
    public var matchScore: Double = 2.0            // 主键完全匹配
    public var looseScore: Double = 1.4            // 宽松键匹配（近音）
    public var mismatchPenalty: Double = -1.2      // 不匹配
    public var scriptGapPenalty: Double = -0.8     // 稿件词被跳过（ASR 漏识别）
    public var speechInsertionPenalty: Double = -0.9 // 语音多出的词（即兴穿插）
    public var advanceMinAvgScore: Double = 0.9    // 推进门槛：匹配 token 的平均质量分
    public var advanceMinMatchRatio: Double = 0.6  // 推进门槛：匹配占比（含待确认缓冲）
    public var advanceMinTokens: Int = 2           // 跟随态：至少连续匹配 2 个 token 才推进
    public var resumeMinTokens: Int = 3            // 等待态（滞回）：需更强证据才允许重新接上，防常用词巧合抢跑
    public var resumeMinMatchRatio: Double = 0.8   // 等待态：重新接上的匹配占比门槛
    public var silenceFreezeSeconds: Double = 1.2  // 静音冻结兜底（只显示状态，永不推进）
    public var reanchorAfterSeconds: Double = 1.5  // 持续说话但无匹配多久后才允许重锚定
    public var reanchorWindowBack: Int = 20        // 重锚定回看窗口（局部，防止全文误跳）
    public var reanchorWindowForward: Int = 120    // 重锚定前看窗口（允许跳读一段，但不全文误跳）
    public var reanchorMinTokens: Int = 7          // 特征短语最短长度：短词不触发跳转
    public var reanchorUniqueMargin: Int = 3       // 唯一性判定：最优比次优多出的 token 数
    public var maxDPInputs: Int = 400              // 单次对齐的语音 token 上限

    public init() {}

    /// 稳妥：宁可不跟，不可抢跑。噪声环境 / 口音重时用
    public static var strict: TuningParams {
        var p = TuningParams()
        p.advanceMinAvgScore = 1.2
        p.advanceMinMatchRatio = 0.7
        p.reanchorMinTokens = 6
        p.windowSize = 30
        return p
    }

    /// 均衡：默认
    public static var balanced: TuningParams { TuningParams() }

    /// 紧贴：跟得最紧，噪声环境可能抢跑
    public static var tight: TuningParams {
        var p = TuningParams()
        p.advanceMinAvgScore = 0.7
        p.advanceMinMatchRatio = 0.5
        p.windowSize = 50
        p.reanchorAfterSeconds = 1.0
        return p
    }

    /// 预设名（PRD 3.1 四级参数预设）
    public static func preset(named name: String) -> TuningParams {
        switch name {
        case "稳妥": return .strict
        case "紧贴": return .tight
        default: return .balanced
        }
    }
}
