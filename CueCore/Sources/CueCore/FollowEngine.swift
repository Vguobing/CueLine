import Foundation

// MARK: - 跟读状态

public enum FollowState: String, Sendable {
    case following = "跟随中"
    case waiting = "等待中"
    case finished = "已读完"
}

/// 引擎事件（诊断面板用，PRD 3.1）
public struct EngineEvent: Identifiable, Sendable {
    public enum Kind: String, Sendable {
        case advance = "推进"
        case manual = "手动接管"
        case reset = "重置"
    }
    public let id = UUID()
    public let time: Date
    public let kind: Kind
    public let from: Int
    public let to: Int
    public let detail: String
}

/// 诊断快照（PRD F-11 实时诊断面板）
public struct DiagnosticsSnapshot: Sendable {
    public let state: FollowState
    public let cursor: Int
    public let scriptTokenCount: Int
    public let lastAvgScore: Double
    public let lastMatchedRatio: Double
    public let lastDeltaRaw: String
    public let lagMs: Double
    public let silent: Bool
    public let events: [EngineEvent]
}

/// 跟读引擎：单一游标驱动（PRD 0.3 第 3 条）。
/// 自动跟读、手动拖动、匀速滚动共用同一个 `cursor`。
///
/// Phase 4 清理：旧 DP 对齐入口 `consume(cumulative:at:)` / `consumeFull(cumulative:at:)` 已删除
/// （V0.0.042 起「识别→光标」走 `FollowMatcher.follow` + `setCursor`）。
/// 现仅保留 App 仍在用的控制与诊断接口：init / cursor / state /
/// setCursor / takeover / reset / diagnostics。
public final class FollowEngine: @unchecked Sendable {
    /// 静音冻结兜底（只显示状态，永不推进）
    public static let silenceFreezeSeconds: Double = 1.2
    public let script: ScriptIndex

    /// 阅读游标：下一个未读 token 索引
    public private(set) var cursor: Int = 0
    public private(set) var state: FollowState = .waiting

    /// 最近一次语音输入时间（旧 consume 路径写入；保留字段使 diagnostics 口径不变）
    private var lastSpeechAt: Date?
    private var lastAdvanceAt: Date?
    private var lastAvgScore: Double = 0
    private var lastMatchedRatio: Double = 0
    private var lastDeltaRaw: String = ""
    private var events: [EngineEvent] = []
    private let lock = NSLock()

    public init(script: String) {
        self.script = ScriptIndex(rawText: script)
    }

    // MARK: - 手动接管（PRD F-05：松手后语音追踪从新位置续接）

    /// 直接跳转游标（拖动松手 / 回到开头 / 跳到末尾）。
    /// `currentCumulative` 为旧 consume 路径吸收 ASR 累积串而保留的参数，现不参与计算。
    public func takeover(cursor newCursor: Int, currentCumulative: String) {
        lock.lock()
        defer { lock.unlock() }
        let old = cursor
        let clamped = max(0, min(newCursor, script.tokens.count))
        cursor = clamped
        state = clamped >= script.tokens.count ? .finished : .following
        appendEvent(.manual, from: old, to: clamped, detail: "手动接管")
    }

    /// 直接设置游标（FollowMatcher 路径用：只推进光标）
    public func setCursor(_ newCursor: Int) {
        lock.lock()
        defer { lock.unlock() }
        let clamped = max(0, min(newCursor, script.tokens.count))
        let old = cursor
        cursor = clamped
        state = clamped >= script.tokens.count ? .finished : .following
        lastAdvanceAt = Date()
        appendEvent(.advance, from: old, to: clamped, detail: "FollowMatcher 推进")
    }

    /// 重置到稿件开头
    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        cursor = 0
        state = .waiting
        appendEvent(.reset, from: 0, to: 0, detail: "重置")
    }

    /// 诊断快照（线程安全）
    public func diagnostics(now: Date = Date()) -> DiagnosticsSnapshot {
        lock.lock()
        defer { lock.unlock() }
        let silent: Bool
        if let last = lastSpeechAt {
            silent = now.timeIntervalSince(last) >= Self.silenceFreezeSeconds
        } else {
            silent = true
        }
        var lag: Double = 0
        if case .following = state, let adv = lastAdvanceAt, let sp = lastSpeechAt {
            lag = adv.timeIntervalSince(sp) * 1000
        }
        return DiagnosticsSnapshot(
            state: state,
            cursor: cursor,
            scriptTokenCount: script.tokens.count,
            lastAvgScore: lastAvgScore,
            lastMatchedRatio: lastMatchedRatio,
            lastDeltaRaw: lastDeltaRaw,
            lagMs: lag,
            silent: silent,
            events: Array(events.suffix(50))
        )
    }

    // MARK: - 工具

    private func appendEvent(_ kind: EngineEvent.Kind, from: Int, to: Int, detail: String) {
        events.append(EngineEvent(time: Date(), kind: kind, from: from, to: to, detail: detail))
        if events.count > 200 {
            events.removeFirst(events.count - 200)
        }
    }
}
