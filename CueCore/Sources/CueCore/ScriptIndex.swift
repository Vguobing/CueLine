import Foundation
import CoreFoundation

// MARK: - Token 定义

/// 对齐的基本单元：中文按字，英文按单词。
/// - `raw`: 原文显示片段（用于 UI 高亮与滚动定位）
/// - `key`: 主音近键（中文=无声调拼音；英文=小写单词），这是「听得错但定位不错」的关键
/// - `looseKey`: 宽松键（zh/ch/sh 折叠为 z/c/s 等），容忍口音与近音字
public struct ScriptToken: Equatable, Sendable {
    public let raw: String
    public let key: String
    public let looseKey: String
    /// token 在原始字符串中的 UTF-16 范围（用于 UI 定位）
    public let utf16Range: Range<Int>

    public init(raw: String, key: String, looseKey: String, utf16Range: Range<Int>) {
        self.raw = raw
        self.key = key
        self.looseKey = looseKey
        self.utf16Range = utf16Range
    }
}

// MARK: - 文本归一化（PRD 2.2 第 1 层）

public enum TextNormalizer {
    /// 中文数字字符（数字读法归一用）
    private static let digitChinese: [String] = ["零", "一", "二", "三", "四", "五", "六", "七", "八", "九"]

    /// 归一化流水线：全半角 → 繁转简 → 小写 → 独立数字串转中文读法 → 去标点符号。
    /// 稿件与识别结果必须走同一套流水线，保证两侧可比。
    public static func normalize(_ raw: String) -> String {
        var s = raw

        // 1. 全角 → 半角
        s = s.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? s
        // 2. 繁体 → 简体
        s = s.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false) ?? s
        // 3. 英文统一小写
        s = s.lowercased()

        // 4. 独立数字串 → 中文数字读法（如 2026 → 二零二六）。
        //    仅处理两侧不紧邻字母/数字的数字串（"iPhone17" 这类词内数字保留原样）。
        s = convertStandaloneDigits(in: s)

        // 5. 去标点：只保留汉字、拉丁字母和空格；连字符替换为空格（"state-of-the-art" → 三个词）
        s = s.replacingOccurrences(of: "-", with: " ")
        s = s.replacingOccurrences(of: "–", with: " ")
        s = s.replacingOccurrences(of: "—", with: " ")
        var out = String.UnicodeScalarView()
        for scalar in s.unicodeScalars {
            let v = scalar.value
            let isHan = (v >= 0x4E00 && v <= 0x9FFF) || (v >= 0x3400 && v <= 0x4DBF)
            let isLatin = (v >= 0x41 && v <= 0x5A) || (v >= 0x61 && v <= 0x7A)
            let isSpace = v == 0x20
            if isHan || isLatin || isSpace {
                out.append(scalar)
            } else if v == 0x09 || v == 0x0A || v == 0x0D {
                out.append(" ") // 换行/制表符当作词分隔
            }
            // 其余（标点、emoji、符号）丢弃
        }
        return String(out)
    }

    /// 独立数字串 → 中文数字（逐位读法）。两侧同样处理，因此「2026」与「二零二六」可互相匹配。
    private static func convertStandaloneDigits(in s: String) -> String {
        let scalars = Array(s.unicodeScalars)
        var out = String.UnicodeScalarView()
        var i = 0
        while i < scalars.count {
            let v = scalars[i].value
            if v >= 0x30 && v <= 0x39 { // ASCII 数字
                // 先找出完整数字串，再判断边界（串内邻居必是数字，不能逐字判断）
                var end = i
                while end + 1 < scalars.count, scalars[end + 1].value >= 0x30, scalars[end + 1].value <= 0x39 {
                    end += 1
                }
                let prev = i > 0 ? scalars[i - 1].value : 0
                let next = end + 1 < scalars.count ? scalars[end + 1].value : 0
                if isLetterOrDigit(prev) || isLetterOrDigit(next) {
                    // 词内数字（如 iPhone17）保留原样
                    for k in i...end { out.append(scalars[k]) }
                } else {
                    for k in i...end {
                        let d = Int(scalars[k].value - 0x30)
                        out.append(String(digitChinese[d]).unicodeScalars.first!)
                    }
                }
                i = end + 1
                continue
            }
            out.append(scalars[i])
            i += 1
        }
        return String(out)
    }

    private static func isLetterOrDigit(_ v: UInt32) -> Bool {
        let isDigit = v >= 0x30 && v <= 0x39
        let isLatin = (v >= 0x41 && v <= 0x5A) || (v >= 0x61 && v <= 0x7A)
        return isDigit || isLatin
    }
}

// MARK: - 拼音音近键（PRD 2.2 第 2 层）

public enum PhoneticKey {
    /// 字 → 无声调拼音 缓存（一个字最多查询一次系统变换）
    private static let lock = NSLock()
    private nonisolated(unsafe) static var cache: [String: String] = [:]

    /// 单个汉字 → 无声调拼音（如「你」→ "ni"）。多音字由系统按上下文取最常见读音。
    public static func pinyinKey(of hanzi: String) -> String {
        lock.lock()
        if let hit = cache[hanzi] {
            lock.unlock()
            return hit
        }
        lock.unlock()

        let mutable = NSMutableString(string: hanzi)
        CFStringTransform(mutable, nil, kCFStringTransformMandarinLatin, false)
        var key = stripToneMarks(mutable as String).lowercased()

        // 变换失败（生僻字等）时退回原字，保证键非空且稳定
        if key.isEmpty || key.contains(" ") {
            key = hanzi
        }

        lock.lock()
        cache[hanzi] = key
        lock.unlock()
        return key
    }

    /// 宽松键：zh/ch/sh → z/c/s 折叠，容忍平翘舌口音
    public static func looseKey(from key: String) -> String {
        var s = key
        s = s.replacingOccurrences(of: "zh", with: "z")
        s = s.replacingOccurrences(of: "ch", with: "c")
        s = s.replacingOccurrences(of: "sh", with: "s")
        return s
    }

    /// NFD 分解后过滤 U+0300~U+036F 组合声调符号（如 nǐ → ni）
    static func stripToneMarks(_ s: String) -> String {
        let decomposed = s.decomposedStringWithCanonicalMapping
        var out = String.UnicodeScalarView()
        for scalar in decomposed.unicodeScalars {
            if scalar.value >= 0x0300 && scalar.value <= 0x036F { continue }
            out.append(scalar)
        }
        return String(out)
    }
}

// MARK: - 分词与稿件索引

/// 一份稿件的预计算索引：分词 + 音近键 + UI 定位映射。加载时构建一次。
public struct ScriptIndex: Sendable {
    public let rawText: String
    public let tokens: [ScriptToken]
    /// token 级主键序列（与 `tokens` 一一对应，下标即 token 下标）。
    /// FollowMatcher 的稿件侧输入就是它：中文逐字、英文整词、数字逐位都是 1 token = 1 键，
    /// 保证「识别 → 游标」全程同一口径（不再按字符数键导致英文单词/数字错位）。
    public let tokenKeys: [String]
    /// 每个分段（空行分隔）对应的 token 起止索引，用于分段跳转
    public let paragraphs: [Range<Int>]

    public init(rawText: String) {
        let tokens = ScriptIndex.tokenize(rawText)
        self.rawText = rawText
        self.tokens = tokens
        self.tokenKeys = tokens.map(\.key)
        self.paragraphs = ScriptIndex.computeParagraphs(tokens: tokens, rawText: rawText)
    }

    /// 分词：归一化后的文本中，汉字逐字成 token，连续拉丁字母成一个词 token。
    /// 同时记录 token 在【原始字符串】中的 UTF-16 范围（UI 直接用原文渲染定位）。
    static func tokenize(_ raw: String) -> [ScriptToken] {
        var tokens: [ScriptToken] = []
        var utf16Offset = 0

        var latinBuf: [String] = []      // 累积英文单词的字符簇
        var latinStartUTF16 = 0

        func flushLatin(_ endUTF16: Int) {
            guard !latinBuf.isEmpty else { return }
            let word = latinBuf.joined()
            let key = word.lowercased()
            tokens.append(ScriptToken(
                raw: word, key: key, looseKey: PhoneticKey.looseKey(from: key),
                utf16Range: latinStartUTF16..<endUTF16
            ))
            latinBuf.removeAll(keepingCapacity: true)
        }

        var idx = raw.startIndex
        while idx < raw.endIndex {
            // 逐字素簇处理（emoji、组合字符安全）
            let clusterEnd = raw.index(after: idx)
            let cluster = String(raw[idx..<clusterEnd])
            let clusterStartUTF16 = utf16Offset
            utf16Offset += cluster.utf16.count

            let normCluster = TextNormalizer.normalize(cluster)

            if normCluster.isEmpty {
                // 标点/符号：分隔符。中断英文词累积。
                flushLatin(clusterStartUTF16)
                idx = clusterEnd
                continue
            }

            for scalar in normCluster.unicodeScalars {
                let v = scalar.value
                if v == 0x20 {
                    flushLatin(clusterStartUTF16)
                } else if v >= 0x4E00 && v <= 0x9FFF || (v >= 0x3400 && v <= 0x4DBF) {
                    flushLatin(clusterStartUTF16)
                    let key = PhoneticKey.pinyinKey(of: String(scalar))
                    tokens.append(ScriptToken(
                        raw: cluster, key: key, looseKey: PhoneticKey.looseKey(from: key),
                        utf16Range: clusterStartUTF16..<utf16Offset
                    ))
                } else {
                    // 拉丁字母：累积成词
                    if latinBuf.isEmpty {
                        latinStartUTF16 = clusterStartUTF16
                    }
                    latinBuf.append(String(scalar))
                }
            }
            idx = clusterEnd
        }
        flushLatin(utf16Offset)
        return tokens
    }

    /// 分段：按原文空行（连续两个换行）切分，返回各段覆盖的 token 索引范围
    static func computeParagraphs(tokens: [ScriptToken], rawText: String) -> [Range<Int>] {
        guard !tokens.isEmpty else { return [] }
        let ns = rawText as NSString
        var result: [Range<Int>] = []
        var start = 0
        var lastEnd = tokens[0].utf16Range.upperBound
        for i in 1..<tokens.count {
            let tok = tokens[i]
            if tok.utf16Range.lowerBound > lastEnd {
                let gap = ns.substring(with: NSRange(lastEnd..<tok.utf16Range.lowerBound))
                if gap.contains("\n\n") || gap.contains("\r\n\r\n") {
                    result.append(start..<i)
                    start = i
                }
            }
            lastEnd = tok.utf16Range.upperBound
        }
        result.append(start..<tokens.count)
        return result
    }
}
