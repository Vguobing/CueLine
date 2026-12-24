import Foundation

/// 增量转写差异提取（PRD 2.2 第 3 层）。
/// ASR 返回的是【累积】文本，其中尾部 volatile 部分会随时改写；
/// 本结构负责把「累积串」转成「新增内容」并检测改写（revision）。
/// 移植参考 sashamitrovich/Cue 的 TranscriptDeltaTracker 思路（MIT）。
public struct TranscriptDeltaTracker {
    private(set) var lastCumulative: String = ""
    /// 上次累积串的 scalar 长度
    private(set) var lastLength: Int = 0

    public init() {}

    /// 单次转写差异结果
    public struct Delta: Equatable, Sendable {
        /// 本次需要处理的原始文本（公共前缀之后的新内容）
        public let newTail: String
        /// 是否发生了改写（上次尾部被 ASR 重写）
        public let revised: Bool
        /// 公共前缀长度（scalar 计）
        public let commonPrefixScalars: Int
        public static let empty = Delta(newTail: "", revised: false, commonPrefixScalars: 0)
    }

    /// 输入最新累积串，返回增量。
    /// - 纯追加：newTail = 新增部分
    /// - 改写：newTail = 公共前缀之后的全部新文本（含被重写的部分），revised = true
    public mutating func update(_ cumulative: String) -> Delta {
        let old = lastCumulative
        let oldScalars = Array(old.unicodeScalars)
        let newScalars = Array(cumulative.unicodeScalars)

        var cp = 0
        let minLen = min(oldScalars.count, newScalars.count)
        while cp < minLen && oldScalars[cp] == newScalars[cp] {
            cp += 1
        }

        let tail = String(String.UnicodeScalarView(newScalars[cp...]))
        let revised = cp < oldScalars.count && oldScalars.count > 0

        lastCumulative = cumulative
        lastLength = newScalars.count

        if tail.isEmpty {
            return .empty
        }
        return Delta(newTail: tail, revised: revised, commonPrefixScalars: cp)
    }

    /// 重置（换稿件 / 手动接管时调用）
    public mutating func reset() {
        lastCumulative = ""
        lastLength = 0
    }
}
