import Foundation

/// 语音 token（轻量，用于近期语音缓冲与重锚定）
struct SpeechTok: Equatable {
    let key: String
    let looseKey: String
}

/// 引擎事件（诊断面板与跟读会话日志用，PRD 3.1）
public struct EngineEvent: Identifiable, Sendable {
    public enum Kind: String, Sendable {
        case advance = "推进"
        case wait = "等待"
        case reanchor = "重锚定"
        case rollback = "回退纠错"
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
public final class FollowEngine: @unchecked Sendable {
    public let script: ScriptIndex
    public var params: TuningParams

    /// 阅读游标：下一个未读 token 索引
    public private(set) var cursor: Int = 0
    public private(set) var state: FollowState = .waiting

    private var tracker = TranscriptDeltaTracker()
    private var recentSpeech: [SpeechTok] = []
    /// 待确认缓冲：不足「连续匹配数」门槛的语音 token 攒在这里，跨增量累积证据。
    /// 单个噪声字永远凑不齐门槛 → 防误推进；慢速朗读也能推进（两个字拼一次证据）。
    private var pending: [SpeechTok] = []
    /// 回退纠错快照栈：(推进前的游标, 该次推进消费到的累积串 scalar 位置)。栈底为基准，永不弹出。
    private var snapshots: [(cursorBefore: Int, fedScalars: Int)] = []
    private var waitingSince: Date?
    private var lastSpeechAt: Date?
    private var lastAdvanceAt: Date?
    private var lastAvgScore: Double = 0
    private var lastMatchedRatio: Double = 0
    private var lastDeltaRaw: String = ""
    private var events: [EngineEvent] = []
    private let lock = NSLock()

    public init(script: String, params: TuningParams = .balanced) {
        self.script = ScriptIndex(rawText: script)
        self.params = params
        self.snapshots = [(0, 0)]
    }

    // MARK: - 主入口：消费一次 ASR 累积转写

    /// `cumulative` 为 ASR 最新累积文本（含 volatile 尾部）。
    public func consume(cumulative: String, at now: Date = Date()) {
        lock.lock()
        defer { lock.unlock() }
        lastSpeechAt = now

        let delta = tracker.update(cumulative)
        lastDeltaRaw = delta.newTail

        // 1. 改写回退：ASR 重写了 volatile 尾部 → 回滚到安全快照再重喂（小范围回退纠错）
        if delta.revised {
            rollback(toScalar: delta.commonPrefixScalars)
        }

        // 2. 增量文本 → 归一化 + 分词 + 音近键（记录每个 token 在增量串内的 scalar 终点，供快照记账）
        let speechTokens = tokenizeSpeech(delta.newTail)
        guard !speechTokens.isEmpty else { return }
        for (tok, _) in speechTokens {
            recentSpeech.append(SpeechTok(key: tok.key, looseKey: tok.looseKey))
        }
        if recentSpeech.count > 40 {
            recentSpeech.removeFirst(recentSpeech.count - 40)
        }

        // 3. 窄窗口局部对齐（PRD 2.2 第 4 层：单调向前 + 置信度门控）
        // 滞回双门槛：跟随态松（跟得紧）；等待/丢失态严（常用词巧合不足以重新接上）
        let isFollowing = state == .following
        let minTokens = isFollowing ? params.advanceMinTokens : max(params.resumeMinTokens, params.advanceMinTokens)
        let minRatio = isFollowing ? params.advanceMinMatchRatio : max(params.resumeMinMatchRatio, params.advanceMinMatchRatio)
        // 待确认缓冲拼在新增量前面，跨增量累积匹配证据
        let combined = pending + speechTokens.map { $0.0 }
        let outcome = align(speech: combined, from: cursor, minMatchTokens: minTokens, minRatio: minRatio)
        if let r = outcome.qualifying,
           r.endPos > cursor - params.backtrack {
            // 快照记账：本次推进消费到累积串的哪个 scalar 位置（改写回退时按此精确回滚）。
            // 注意路径含 pending 时，消费的新增量 token 数 = r.consumed - pending.count
            let newConsumed = max(0, r.consumed - pending.count)
            let fedScalars: Int
            if newConsumed == 0 {
                fedScalars = delta.commonPrefixScalars
            } else {
                fedScalars = delta.commonPrefixScalars + speechTokens[newConsumed - 1].1
            }
            pushSnapshot(cursorBefore: cursor, fedScalars: fedScalars)
            cursor = r.endPos
            state = cursor >= script.tokens.count ? .finished : .following
            waitingSince = nil
            lastAdvanceAt = now
            lastAvgScore = r.avgScore
            lastMatchedRatio = r.matchedRatio
            pending.removeAll()
            appendEvent(.advance, from: r.startPos, to: r.endPos,
                        detail: String(format: "匹配质量%.1f 匹配%d/%d", r.avgScore, r.matched, r.consumed))
        } else {
            // 4. 算法性等待：没有新的可匹配锚点 → 游标自然停住，不抢跑不重置（PRD 2.2 第 5 层）
            // 缓冲策略：完全没匹配（纯即兴/噪声）→ 清空（不占证据窗口）；
            // 有零星匹配但证据不足 → 保留尾部累积证据（防单个噪声字推进）
            if let any = outcome.bestAny, any.matched >= 1 {
                pending.append(contentsOf: speechTokens.map { $0.0 })
                if pending.count > 4 {
                    pending.removeFirst(pending.count - 4)
                }
            } else {
                pending.removeAll()
            }
            if state == .following {
                state = .waiting
                appendEvent(.wait, from: cursor, to: cursor, detail: "无新锚点，原地等待")
            }
            // waitingSince 兜底（回滚后可能为空）：进入等待即计时
            if waitingSince == nil && (state == .waiting || state == .lost) {
                waitingSince = now
            }
            // 持续有语音但匹配不上（穿插/跳读）达到时限 → 尝试特征短语重锚定。
            // 等待与待重锚定两种状态都持续重试；静音期间不会进入本分支（静音时无新增量）。
            if (state == .waiting || state == .lost), let since = waitingSince {
                // 手动跳转保持期：期间游标原地等用户读到附近，禁止重锚定把游标拉走（P0-2）
                let inHold = holdUntil.map { now < $0 } ?? false
                if !inHold && now.timeIntervalSince(since) >= params.reanchorAfterSeconds {
                    tryReanchor(at: now)
                }
            }
        }
    }

    // MARK: - 全量重对齐模式（SpeechAnalyzer 路径专用）

    /// 苹果新引擎的 volatile 流会大段改写已出的转写文本，
    /// 增量 delta + 回退机制是按旧引擎的小幅改写设计的，遇到大改写会深撤回并卡死。
    /// 本模式每次拿【完整累积转写】对全文重新对齐一次（QCam/开源同类做法），
    /// 天然免疫改写；单调性由 endPos ≥ cursor - backtrack 保证。
    /// 连续无推进计数：全量模式下持续匹配不上时，放宽单调门槛允许强证据回退/前跳
    private var stuckUpdates = 0
    /// 手动跳转后的单调保持期：期间游标原地等用户读到附近，不被声源拉回
    private var holdUntil: Date?

    public func consumeFull(cumulative: String, at now: Date = Date()) {
        lock.lock()
        defer { lock.unlock() }
        lastSpeechAt = now
        lastDeltaRaw = String(cumulative.suffix(24))

        let speech = tokenizeSpeech(cumulative).map { $0.0 }
        guard !speech.isEmpty else { return }
        for t in speech {
            recentSpeech.append(SpeechTok(key: t.key, looseKey: t.looseKey))
        }
        if recentSpeech.count > 40 {
            recentSpeech.removeFirst(recentSpeech.count - 40)
        }

        let tail = Array(speech.suffix(120))
        let result = alignWholeScript(speech: tail, from: cursor)
        // 单调地板：正常时只许前进（允许小幅回退纠错）；
        // 连续 4 次更新无推进（环境声污染/误推进卡死）→ 放宽到全稿，用强证据找回真实位置
        stuckUpdates += 1
        let floor: Int
        if let hold = holdUntil, now < hold {
            // 手动跳转保持期：游标原地等用户读到附近，绝不被声源拉回
            floor = max(0, cursor - params.backtrack)
        } else if stuckUpdates >= 4 {
            floor = 0
        } else {
            floor = max(0, cursor - params.backtrack)
        }
        if let r = result {
            // 正常推进：满足单调地板
            let monotonicOK = r.endPos >= floor
            // 强证据找回：卡死状态下，只有「单次对齐连续匹配 ≥6 token 且均分高」的真实短语
            // 才允许无视单调地板（环境杂音的 1~2 字误配永远不够格，防止游标瞬移）
            let strongRecovery = stuckUpdates >= 4 && r.matched >= 6 && r.avgScore >= 1.2
            if monotonicOK || strongRecovery {
                let relaxed = monotonicOK ? false : true
                stuckUpdates = 0
                cursor = r.endPos
                state = cursor >= script.tokens.count ? .finished : .following
                waitingSince = nil
                lastAdvanceAt = now
                lastAvgScore = r.avgScore
                lastMatchedRatio = r.matchedRatio
                pending.removeAll()
                appendEvent(.advance, from: r.startPos, to: r.endPos,
                            detail: String(format: "全量对齐 匹配%d/%d%@", r.matched, r.consumed,
                                           relaxed ? "（强证据找回）" : ""))
            } else {
                // 算法性等待：没有可信锚点就停住（不猜、不抢跑）
                if state == .following {
                    state = .waiting
                    appendEvent(.wait, from: cursor, to: cursor, detail: "全量对齐无新锚点")
                }
                if waitingSince == nil && (state == .waiting || state == .lost) {
                    waitingSince = now
                }
            }
        } else {
            if state == .following {
                state = .waiting
                appendEvent(.wait, from: cursor, to: cursor, detail: "全量对齐无新锚点")
            }
            if waitingSince == nil && (state == .waiting || state == .lost) {
                waitingSince = now
            }
        }
    }

    /// 全文窗口对齐：lo=0, hi=末尾；其余规则与窄窗口对齐一致
    private func alignWholeScript(speech: [SpeechTok], from start: Int) -> AlignResult? {
        let m = min(speech.count, params.maxDPInputs)
        guard m > 0, !script.tokens.isEmpty else { return nil }
        let lo = 0
        let hi = script.tokens.count - 1
        let span = hi - lo + 1
        guard span <= 2000 else {
            // 超长稿件退化到宽窗口（防 DP 爆内存）：游标前后各 800
            let outcome = align(speech: speech, from: start,
                                minMatchTokens: params.advanceMinTokens,
                                minRatio: params.advanceMinMatchRatio)
            return outcome.qualifying
        }
        return runAlignment(speech: speech, m: m, lo: lo, hi: hi, span: span,
                            start: start,
                            minMatchTokens: params.advanceMinTokens,
                            minRatio: params.advanceMinMatchRatio,
                            preference: .mostEvidence).qualifying
    }

    // MARK: - 手动接管（PRD F-05：松手后语音追踪从新位置续接）

    public func takeover(cursor newCursor: Int, currentCumulative: String) {
        lock.lock()
        defer { lock.unlock() }
        let old = cursor
        let clamped = max(0, min(newCursor, script.tokens.count))
        cursor = clamped
        state = clamped >= script.tokens.count ? .finished : .following
        waitingSince = nil
        tracker.reset()
        _ = tracker.update(currentCumulative) // 吸收当前累积内容，避免旧文重喂
        snapshots = [(clamped, tracker.lastLength)]
        recentSpeech.removeAll()
        pending.removeAll()
        stuckUpdates = 0
        holdUntil = Date().addingTimeInterval(8) // 单调保持期：游标原地等用户读到附近
        appendEvent(.manual, from: old, to: clamped, detail: "手动接管")
    }

    /// 直接设置游标（FollowMatcher 路径用：只推进光标，不带 tracker/快照等副作用）
    public func setCursor(_ newCursor: Int) {
        lock.lock()
        defer { lock.unlock() }
        let clamped = max(0, min(newCursor, script.tokens.count))
        let old = cursor
        cursor = clamped
        state = clamped >= script.tokens.count ? .finished : .following
        waitingSince = nil
        lastAdvanceAt = Date()
        appendEvent(.advance, from: old, to: clamped, detail: "FollowMatcher 推进")
    }

    /// 重置到稿件开头
    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        cursor = 0
        state = .waiting
        waitingSince = nil
        tracker.reset()
        snapshots = [(0, 0)]
        recentSpeech.removeAll()
        pending.removeAll()
        stuckUpdates = 0
        holdUntil = Date().addingTimeInterval(8)
        appendEvent(.reset, from: 0, to: 0, detail: "重置")
    }

    /// 诊断快照（线程安全）
    public func diagnostics(now: Date = Date()) -> DiagnosticsSnapshot {
        lock.lock()
        defer { lock.unlock() }
        let silent: Bool
        if let last = lastSpeechAt {
            silent = now.timeIntervalSince(last) >= params.silenceFreezeSeconds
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

    // MARK: - 内部：改写回退

    private func rollback(toScalar cp: Int) {
        var rolled = 0
        while snapshots.count > 1 && snapshots.last!.fedScalars > cp {
            rolled += 1
            snapshots.removeLast()
        }
        let target = snapshots.last!.cursorBefore
        if rolled > 0 && target != cursor {
            appendEvent(.rollback, from: cursor, to: target,
                        detail: "ASR改写尾部，回滚\(rolled)次推进")
            cursor = target
            state = .waiting
            waitingSince = nil
        }
    }

    private func pushSnapshot(cursorBefore: Int, fedScalars: Int) {
        snapshots.append((cursorBefore, fedScalars))
        if snapshots.count > 16 {
            snapshots.removeFirst(snapshots.count - 16)
        }
    }

    // MARK: - 内部：窄窗口局部对齐（Needleman-Wunsch 变体，单调向前）

    private struct AlignResult {
        let startPos: Int
        let endPos: Int
        let avgScore: Double      // 匹配上的 token 的平均质量分（即兴插入不稀释）
        let matched: Int
        let consumed: Int         // 消费的语音 token 数
        let matchedRatio: Double
    }

    /// 对齐结果：qualifying = 通过全部门槛的最优终点；bestAny = 不设门槛的最佳候选（缓冲策略用）
    private struct AlignOutcome {
        let qualifying: AlignResult?
        let bestAny: AlignResult?
    }

    /// 在 [cursor-backtrack, cursor+windowSize] 内为 speech 找最优对齐路径。
    /// 转移：匹配(+主键/宽松键分) / 语音插入(即兴, 小罚) / 稿件跳跃(漏读, 中罚)。
    private func align(speech: [SpeechTok], from start: Int,
                       minMatchTokens: Int, minRatio: Double) -> AlignOutcome {
        let m = min(speech.count, params.maxDPInputs)
        guard m > 0 else { return AlignOutcome(qualifying: nil, bestAny: nil) }
        let lo = max(0, start - params.backtrack)
        let hi = min(script.tokens.count - 1, start + params.windowSize)
        guard hi >= lo else { return AlignOutcome(qualifying: nil, bestAny: nil) }
        let span = hi - lo + 1
        let outcome = runAlignment(speech: speech, m: m, lo: lo, hi: hi, span: span,
                                   start: start,
                                   minMatchTokens: minMatchTokens, minRatio: minRatio)
        return outcome
    }

    /// 终点选择策略：窄窗口取「均分最高」（跟得紧）；全量模式取「证据最多、相同则最靠后」
    /// （完整累积转写的对齐里，路径上每个前缀的均分都一样高，按均分选会永远停在开头）
    private enum SelectionPreference { case highestAvg, mostEvidence }

    /// 对齐 DP 核心（窄窗口与全文窗口共用）
    private func runAlignment(speech: [SpeechTok], m: Int, lo: Int, hi: Int, span: Int,
                              start: Int, minMatchTokens: Int, minRatio: Double,
                              preference: SelectionPreference = .highestAvg) -> AlignOutcome {

        // dp[i][j]：消费 i 个语音 token、对齐到窗口第 j 位的总得分（含插入/跳跃罚分，用于选路径）
        var dp = Array(repeating: Array(repeating: 0.0, count: span + 1), count: m + 1)
        // matchSum[i][j]：路径上「匹配得分」之和（只含匹配项，用于质量门控）
        var matchSum = Array(repeating: Array(repeating: 0.0, count: span + 1), count: m + 1)
        // matched[i][j]：路径上匹配成功的 token 数
        var matched = Array(repeating: Array(repeating: 0, count: span + 1), count: m + 1)
        // endsMatch[i][j]：路径最后一步是否为「匹配」（全量模式终点语义：读到最后一个匹配字）
        var endsMatch = Array(repeating: Array(repeating: false, count: span + 1), count: m + 1)
        // gapCount[i][j]：路径上跳过的稿件 token 数（全量模式防「匹配开头+空跳到末尾」）
        var gapCount = Array(repeating: Array(repeating: 0, count: span + 1), count: m + 1)

        // 初始：空语音对齐到第 j 位 = 跳过了 j 个稿件 token（防窗口内远端白嫖跳读）
        for j in 0...span {
            dp[0][j] = Double(j) * params.scriptGapPenalty
        }

        for i in 1...m {
            let s = speech[i - 1]
            for jj in 0...span {
                // 1. 语音插入（即兴/噪声，不计入匹配质量）——必然存在的转移，作初始值
                var best = dp[i - 1][jj] + params.speechInsertionPenalty
                var bestMatchSum = matchSum[i - 1][jj]
                var bestMatched = matched[i - 1][jj]
                var bestEndsMatch = false
                var bestGaps = gapCount[i - 1][jj]
                if jj > 0 {
                    let t = script.tokens[lo + jj - 1]
                    let score: Double
                    let isMatch: Bool
                    if s.key == t.key {
                        score = params.matchScore
                        isMatch = true
                    } else if s.looseKey == t.looseKey {
                        score = params.looseScore
                        isMatch = true
                    } else {
                        score = params.mismatchPenalty
                        isMatch = false
                    }
                    // 2. 匹配 / 失配
                    let vMatch = dp[i - 1][jj - 1] + score
                    if vMatch > best {
                        best = vMatch
                        bestMatchSum = matchSum[i - 1][jj - 1] + (isMatch ? score : 0)
                        bestMatched = matched[i - 1][jj - 1] + (isMatch ? 1 : 0)
                        bestEndsMatch = isMatch
                        bestGaps = gapCount[i - 1][jj - 1]
                    }
                    // 3. 稿件跳跃（ASR 漏识别/快读）
                    let vGap = dp[i][jj - 1] + params.scriptGapPenalty
                    if vGap > best {
                        best = vGap
                        bestMatchSum = matchSum[i][jj - 1]
                        bestMatched = matched[i][jj - 1]
                        bestEndsMatch = false
                        bestGaps = gapCount[i][jj - 1] + 1
                    }
                }
                dp[i][jj] = best
                matchSum[i][jj] = bestMatchSum
                matched[i][jj] = bestMatched
                endsMatch[i][jj] = bestEndsMatch
                gapCount[i][jj] = bestGaps
            }
        }

        // 找最优终点：qualifying 按「至少连续匹配 N 个」「匹配质量」「匹配占比」三门槛筛选；
        // bestAny 不设门槛（供缓冲策略区分「有零星匹配」与「完全没匹配」）。
        // 门槛必须在单元格筛选内完成：单字匹配平均分恒为最高分，
        // 若只在结果上判 matched 数，会永远选中单字格导致死锁。
        var qEnd = -1, qMatched = 0, qConsumed = 0
        var qAvg = 0.0
        var aEnd = -1, aMatched = 0, aConsumed = 0
        var aAvg = 0.0
        var qFound = false, aFound = false
        for i in 1...m {
            for jj in 0...span {
                let mc = matched[i][jj]
                guard mc >= 1 else { continue }
                let avg = matchSum[i][jj] / Double(mc)
                let ratio = Double(mc) / Double(i)
                if !aFound || avg > aAvg {
                    aFound = true
                    aAvg = avg
                    aEnd = lo + jj
                    aMatched = mc
                    aConsumed = i
                }
                if mc >= minMatchTokens,
                   avg >= params.advanceMinAvgScore,
                   ratio >= minRatio {
                    // 全量模式硬门槛：路径总分必须撑得起匹配证据量。
                    // 否则「匹配开头两字+空跳到全文末尾」的垃圾路径会因终点更远被判最优。
                    let scoreOk: Bool
                    switch preference {
                    case .highestAvg:
                        scoreOk = true
                    case .mostEvidence:
                        // 终点必须是「最后一个动作是匹配」的格子，且跳跃数不能超过匹配数的 2 倍：
                        // 双保险防「匹配开头几个字 + 空跳到全文末尾」的垃圾路径
                        scoreOk = endsMatch[i][jj]
                            && gapCount[i][jj] <= max(4, mc * 2)
                    }
                    if scoreOk {
                        let better: Bool
                        switch preference {
                        case .highestAvg:
                            // 就近优先：均分相近（±0.05）时取离当前游标最近的终点，
                            // 防止窗口内远端常见词组在即兴加字时把游标一口气弹走
                            better = !qFound || avg > qAvg + 0.05 ||
                                     (abs(avg - qAvg) <= 0.05 && lo + jj < qEnd)
                        case .mostEvidence:
                            // 证据最多优先；相同证据取更靠后的终点（读到哪里指哪里）
                            better = !qFound || mc > qMatched || (mc == qMatched && lo + jj > qEnd)
                        }
                        if better {
                            qFound = true
                            qAvg = avg
                            qEnd = lo + jj
                            qMatched = mc
                            qConsumed = i
                        }
                    }
                }
            }
        }

        func make(_ end: Int, _ avg: Double, _ mc: Int, _ consumed: Int) -> AlignResult {
            AlignResult(
                startPos: start,
                endPos: end,
                avgScore: avg,
                matched: mc,
                consumed: consumed,
                matchedRatio: Double(mc) / Double(consumed)
            )
        }
        let qualifying = qFound ? make(qEnd, qAvg, qMatched, qConsumed) : nil
        let bestAny = aFound ? make(aEnd, aAvg, aMatched, aConsumed) : nil
        return AlignOutcome(qualifying: qualifying, bestAny: bestAny)
    }

    // MARK: - 内部：特征短语重锚定（PRD 2.2 第 5 层：跳读/说错一大段后找回位置）

    private func tryReanchor(at now: Date) {
        // 语音尾部常混入杂字（同音误识别、口头发语词）。
        // 从长到短尝试多个短语长度：长短语匹配不上时收缩，直到找到「几乎整段都匹配」的特征短语。
        let maxPhrase = min(12, recentSpeech.count)
        var best = (end: -1, matched: 0, phraseLen: 0)
        var second = 0

        for len in stride(from: maxPhrase, through: params.reanchorMinTokens, by: -1) {
            let phrase = Array(recentSpeech.suffix(len))
            guard phrase.count >= params.reanchorMinTokens else { break }
            let lo = max(0, cursor - params.reanchorWindowBack)
            let hi = min(script.tokens.count - 1, cursor + params.reanchorWindowForward)
            guard hi - lo + 1 >= params.reanchorMinTokens else { return }

            // 在窗口内为每个起点做贪心两指针匹配（允许跳过稿件 token ≤2），
            // 收集达到最短长度的候选，按【终点】合并——跳过容忍会让相邻起点
            // 汇聚到同一终点（同一锚点），不能算作重复出现
            var candidates: [Int: Int] = [:] // 终点 → 最大匹配数
            for pos in lo...hi {
                var si = 0
                var ti = pos
                var m = 0
                var skipped = 0
                while si < phrase.count && ti <= hi {
                    if phrase[si].looseKey == script.tokens[ti].looseKey {
                        m += 1
                        si += 1
                        ti += 1
                        skipped = 0
                    } else {
                        ti += 1
                        skipped += 1
                        if skipped > 2 { break }
                    }
                }
                if m >= params.reanchorMinTokens {
                    candidates[ti] = max(candidates[ti] ?? 0, m)
                }
            }

            let sorted = candidates.sorted { $0.value > $1.value }
            let needMatch = max(params.reanchorMinTokens, len - 1)
            let top = sorted.first
            let secondDistinct = sorted.first { abs($0.key - (top?.key ?? -99)) >= 2 }?.value ?? 0
            if ProcessInfo.processInfo.environment["CUEREBUG"] == "1" {
                let phraseKeys = phrase.map { $0.key }.joined(separator: ",")
                print("[REDEBUG] len=\(len) need=\(needMatch) best=\(top?.value ?? 0)@\(top?.key ?? -1) secondDistinct=\(secondDistinct) phrase=[\(phraseKeys)]")
            }
            if let t = top, t.value >= needMatch, t.value - secondDistinct >= params.reanchorUniqueMargin {
                best = (t.key, t.value, len)
                second = secondDistinct
                break
            }
            // 记录最长的失败尝试（诊断用）
            if best.matched == 0, let t = top {
                best = (t.key, t.value, len)
                second = secondDistinct
            }
        }

        if best.matched >= max(params.reanchorMinTokens, best.phraseLen - 1),
           best.matched - second >= params.reanchorUniqueMargin {
            appendEvent(.reanchor, from: cursor, to: best.end,
                        detail: "特征短语匹配 \(best.matched)/\(best.phraseLen) token")
            cursor = best.end
            state = cursor >= script.tokens.count ? .finished : .following
            waitingSince = nil
            lastAdvanceAt = now
            recentSpeech.removeAll()
            pending.removeAll()
        } else {
            state = .lost
            let phraseDebug = recentSpeech.suffix(maxPhrase).map { $0.key }.joined(separator: ",")
            appendEvent(.wait, from: cursor, to: cursor,
                        detail: "重锚定未确认（最优\(best.matched) 次优\(second)）语音[\(phraseDebug)]")
        }
    }

    // MARK: - 工具

    /// ASR 增量文本 → 语音 token，附每个 token 在增量串内的 scalar 终点（快照记账用）
    private func tokenizeSpeech(_ raw: String) -> [(SpeechTok, Int)] {
        // 逐字素簇归一化，保持与原串 scalar 偏移的对应
        var result: [(SpeechTok, Int)] = []
        var latinBuf = ""
        var latinEndScalar = 0

        func flush(_ endScalar: Int) {
            if !latinBuf.isEmpty {
                let key = latinBuf.lowercased()
                result.append((SpeechTok(key: key, looseKey: PhoneticKey.looseKey(from: key)), endScalar))
                latinBuf = ""
            }
        }

        var scalarOffset = 0
        var idx = raw.startIndex
        while idx < raw.endIndex {
            let clusterEnd = raw.index(after: idx)
            let cluster = String(raw[idx..<clusterEnd])
            let normCluster = TextNormalizer.normalize(cluster)
            scalarOffset += cluster.unicodeScalars.count
            for scalar in normCluster.unicodeScalars {
                let v = scalar.value
                if v == 0x20 {
                    flush(scalarOffset)
                } else if (v >= 0x4E00 && v <= 0x9FFF) || (v >= 0x3400 && v <= 0x4DBF) {
                    flush(scalarOffset)
                    let ch = String(scalar)
                    let key = PhoneticKey.pinyinKey(of: ch)
                    result.append((SpeechTok(key: key, looseKey: PhoneticKey.looseKey(from: key)), scalarOffset))
                } else {
                    latinBuf.unicodeScalars.append(scalar)
                    latinEndScalar = scalarOffset
                }
            }
            idx = clusterEnd
        }
        flush(latinEndScalar)
        return result
    }

    private func appendEvent(_ kind: EngineEvent.Kind, from: Int, to: Int, detail: String) {
        events.append(EngineEvent(time: Date(), kind: kind, from: from, to: to, detail: detail))
        if events.count > 200 {
            events.removeFirst(events.count - 200)
        }
    }
}
