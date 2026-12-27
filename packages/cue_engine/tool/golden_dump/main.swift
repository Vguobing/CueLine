// Swift 侧「对拍向量」生成器：直接用 CueCore 真实实现算出一组输入→输出，写成 JSON。
// Dart 侧 test/golden_test.dart 读同一份 JSON 逐项比对，保证移植后行为与 iOS 原生版一致。
//
// 重新生成（在仓库根目录）：
//   swiftc -o /tmp/cuecore-golden CueCore/Sources/CueCore/*.swift packages/cue_engine/tool/golden_dump/main.swift
//   /tmp/cuecore-golden packages/cue_engine/test/golden/cuecore_golden.json
//
// 注意：本文件与 CueCore 源码同模块编译（不 import CueCore），用到的是 internal 可见的 API。

import Foundation

// MARK: - 测试语料

let validationScript = "大家好，欢迎来到自动验证环节。今天我们测试智能语音跟读功能。第一条要点，文字必须跟着声音滚动。第二条要点，加词的时候要停下来等待。第三条要点，跳读之后要自己找回位置。如果这三条都能做到，说明整条链路已经打通，可以交给用户实测。感谢观看，验证结束。"

let fiveParagraphScript = """
大家好，欢迎来到今天的节目。

今天我们要聊一个非常有意思的话题，人工智能正在改变我们的生活。

这个方法很好，很多人都在用。

另外我还想补充一点，这个方法很好，值得我们认真对待。

感谢收看，我们下期再见。
"""

let tddScript = """
大家好，欢迎来到今天的节目。
今天我们要聊一个非常有意思的话题，人工智能正在改变我们的生活。
这个方法很好，很多人都在用。
另外我还想补充一点，这个方法很好，值得我们认真对待。
感谢收看，我们下期再见。
"""

let mixedCueLineScript = "今天给大家介绍一款全新的提词工具，它的名字叫 CueLine，它最核心的能力是听懂你读到了哪里。"

let scriptSamples: [String] = [
    "大家好欢迎来到今天的节目",
    "大家好，欢迎！",
    "欢迎使用 CueLine 2026 提词器",
    "欢迎使用 CueLine 2026 提词器，感谢收看。",
    "活动到2026年结束。",
    "活动到二零二六年结束。",
    "大家好欢迎使用CueLine提词器",
    "大家好欢迎使用CueLine提词器今天我们讲第一个要点感谢收看我们下期再见",
    mixedCueLineScript,
    validationScript,
    fiveParagraphScript,
    tddScript,
    "Ｈｅｌｌｏ Ｗｏｒｌｄ！",
    "提詞器與語音識別",
    "state-of-the-art",
    "Hello everyone, welcome to the show.",
    "iPhone17 和 2026 年，第 3.14 版。",
    "第一行\n第二行\r\n第三行\r\n\r\n新段落 with English 2025",
    "大家好😀欢迎🎉使用 CueLine！",
    "空行分段\n\n第二段\n\n\n第三段",
    "圆周率是3.14左右。这是第一句.这是第二句",
    "，。！  \n\t",
    "",
]

// MARK: - 1. normalize

let normalizeInputs: [String] = [
    "Ｈｅｌｌｏ Ｗｏｒｌｄ！",
    "提詞器與語音識別",
    "到2026年结束",
    "你好，世界！",
    "state-of-the-art",
    "iPhone17 和 2026 年，第 3.14 版。",
    "２０２６年　全角空格",
    "A—B–C-D",
    "Hello，World！",
    "ＡＢＣ１２３",
    "嗯…这个——那个；好！",
    "简体繁體混合：這個軟體很好用",
    "emoji😀测试🎉",
    "30%的人都说好",
    "x2 + 2026 = 2028",
    "2026th",
    "v2.0发布",
    "  multiple   spaces  ",
    "tabs\tand\nnewlines\r\nhere",
    "「引号」【括号】（圆括号）",
]

// MARK: - 2. pinyin 抽样

var pinyinChars: [String] = []
var seenPinyin = Set<String>()
func addPinyinChar(_ ch: String) {
    if !seenPinyin.contains(ch) {
        seenPinyin.insert(ch)
        pinyinChars.append(ch)
    }
}
for script in scriptSamples + normalizeInputs {
    for scalar in script.unicodeScalars {
        let v = scalar.value
        if (v >= 0x4E00 && v <= 0x9FFF) || (v >= 0x3400 && v <= 0x4DBF) {
            addPinyinChar(String(scalar))
        }
    }
}
for v in stride(from: 0x4E00, through: 0x9FFF, by: 97) {
    if let s = Unicode.Scalar(v) { addPinyinChar(String(s)) }
}
for v in stride(from: 0x3400, through: 0x4DBF, by: 53) {
    if let s = Unicode.Scalar(v) { addPinyinChar(String(s)) }
}
for ch in ["嗯", "啊", "哦", "长", "行", "乐", "了", "的", "得", "地", "重", "还", "都", "为"] {
    addPinyinChar(ch)
}

// MARK: - 3. scripts

var scriptEntries: [[String: Any]] = []
for text in scriptSamples {
    let index = ScriptIndex(rawText: text)
    scriptEntries.append([
        "text": text,
        "tokens": index.tokens.map { t -> [String: Any] in
            [
                "raw": t.raw, "key": t.key, "looseKey": t.looseKey,
                "start": t.utf16Range.lowerBound, "end": t.utf16Range.upperBound,
            ]
        },
        "tokenKeys": index.tokenKeys,
        "paragraphs": index.paragraphs.map { [$0.lowerBound, $0.upperBound] },
    ])
}

// MARK: - 4. follow 矩阵

struct FollowCase {
    let script: String
    let heard: String
    let nearWindow: Int
    let nearMatch: Int
    let fuzzyWindow: Int
    let fuzzyMin: Double
    let skipLen: Int
}

let followInputs: [(String, [String])] = [
    ("大家好欢迎来到今天的节目", ["大家", "大家好", "大家好欢迎", "大家好欢迎来到", "大家好欢迎来到今天的节目"]),
    ("大家好欢迎来到", ["大家好", "大家好嗯", "大家好嗯欢迎", "大家好乱七八糟"]),
    ("大家好欢迎来到今天的节目感谢收看我们下期再见", ["大家好", "大家好感谢收看我们下期再见", "感谢收看我们下期再见"]),
    (mixedCueLineScript, [
        "今天给大家介绍一款全新的提词工具它的名字叫CueLine",
        "今天给大家介绍一款全新的提词工具它的名字叫CueLine它最核心的能力是听懂你读到了哪里",
        "今天给大家介绍一款全新的提词工具它的名字叫CueLine它最核心的能力",
    ]),
    ("活动到2026年结束。", ["活动到二零二六", "活动到二零二六年结束", "活动到2026", "活动到2026年结束", "活动到二零二六年结束", "活动到二零"]),
    ("活动到二零二六年结束。", ["活动到2026", "活动到2026年结束"]),
    ("欢迎使用 CueLine 2026 提词器，感谢收看。", [
        "欢迎使用CueLine", "欢迎使用CueLine2026", "欢迎使用CueLine2026提词器感谢收看",
        "欢迎使用CueLine二零二六提词器感谢收看", "欢迎使用CueLine2026提词",
    ]),
    ("大家好欢迎使用CueLine提词器", ["大家好", "大家好欢迎", "大家好欢迎嗯这个那个", "大家好欢迎嗯这个那个使用CueLine", "大家好欢迎使用CueLine提词器"]),
    ("大家好欢迎使用CueLine提词器今天我们讲第一个要点感谢收看我们下期再见", ["大家好", "大家好感谢收看我们下期再见", "大家好欢迎使用CueLine提词器今天我们讲"]),
    (tddScript, [
        "大家好欢迎来到今天的节目",
        "这句话完全不在稿子里",
        "感谢收看我们下期再见",
        "大家好，欢迎来到今天的节目。今天我们要聊一个非常有意思的话题",
    ]),
    (validationScript, [
        "大家好欢迎来到自动验证环节",
        "大家好欢迎来到自动验证环节今天我们测试智能语音跟读功能",
        "感谢观看验证结束",
        "第一条要点文字必须跟着声音滚动第二条要点加词的时候要停下来等待",
        "如果这三条都能做到说明整条链路已经打通",
    ]),
    ("这是第一句.这是第二句", ["这是第一句", "这是第一句这是第二句"]),
    ("Hello everyone, welcome to the show.", [
        "hello everyone", "hello everyone welcome to the show", "hello welcome", "welcome to the show",
    ]),
    (fiveParagraphScript, ["大家好欢迎来到今天的节目", "今天我们要聊一个非常有意思的话题", "感谢收看我们下期再见", "大家好感谢收看"]),
]

var followCases: [[String: Any]] = []
func appendFollowCases(nearWindow: Int = 12, nearMatch: Int = 3, fuzzyWindow: Int = 16, fuzzyMin: Double = 0.8, skipLen: Int = 8) {
    for (script, heards) in followInputs {
        let scriptKeys = ScriptIndex(rawText: script).tokenKeys
        for heard in heards {
            let heardKeys = FollowMatcher.keys(heard)
            var results: [Int] = []
            for cursor in 0...scriptKeys.count {
                let r = FollowMatcher.follow(
                    cursor: cursor, script: scriptKeys, heard: heardKeys,
                    nearWindow: nearWindow, nearMatch: nearMatch, fuzzyWindow: fuzzyWindow,
                    fuzzyMin: fuzzyMin, skipLen: skipLen
                )
                results.append(r)
            }
            followCases.append([
                "script": script, "heard": heard,
                "nearWindow": nearWindow, "nearMatch": nearMatch, "fuzzyWindow": fuzzyWindow,
                "fuzzyMin": fuzzyMin, "skipLen": skipLen,
                "results": results,
            ])
        }
    }
}
appendFollowCases()
// 参数变体（不同窗口/门槛/相似度/跳段长度）
appendFollowCases(nearMatch: 4, skipLen: 6)
appendFollowCases(nearWindow: 6, fuzzyWindow: 8, fuzzyMin: 0.9, skipLen: 5)
appendFollowCases(nearWindow: 30, fuzzyWindow: 30, fuzzyMin: 0.5, skipLen: 10)

// MARK: - 5. 智能断行

let lineBreakTexts: [String] = [
    validationScript,
    "好，我们开始。",
    "苹果、香蕉、橘子、西瓜、梨。",
    "一二三四五六七八九十甲乙丙丁戊",
    "一二三四五六七八九十甲乙丙丁",
    "一二三四五六七八九十子丑寅卯辰巳午未申酉戌亥",
    "你好\n大家好",
    "好的\n我们开始吧",
    "我们开始\n好",
    "我们开始\n欢迎，好。",
    "开头\n我们开始，好。",
    "圆周率是3.14左右",
    "这是第一句.这是第二句",
    "Hello everyone, welcome to the show.",
    "文字必须跟着声音滚动。",
    fiveParagraphScript,
    tddScript,
    "第一行\r\n第二行\r\n\r\n新段落",
    "价格是3.14元。还有3.15和2.0版本",
    "先这样；然后那样：结束",
    "嗯…那个——这个·还有那个",
    "Welcome to CueLine, the teleprompter app! It follows your voice.",
    "今天讲 CueLine 2026 的新功能，欢迎使用。",
    "短句。又一个短句。第三个短句。第四个短句。第五个短句。第六个短句。",
    "没有任何标点的超长句子用来测试均衡切分是否能把二十八个字切成均匀的几段",
    "，。！  \n\t",
    "",
]

var lineBreakEntries: [[String: Any]] = []
for text in lineBreakTexts {
    for (maxUnits, minUnits) in [(11.0, 4.0), (6.0, 4.0), (8.0, 2.0), (11.0, 0.0)] {
        let index = ScriptIndex(rawText: text)
        let breaks = SmartLineBreak.breakBeforeTokenIndices(
            rawText: text, tokens: index.tokens,
            options: SmartLineBreak.Options(maxUnits: maxUnits, minUnits: minUnits)
        )
        lineBreakEntries.append([
            "text": text, "maxUnits": maxUnits, "minUnits": minUnits,
            "breaks": breaks.sorted(),
        ])
    }
}

// MARK: - 6. 美颜

var skinGrid: [[String: Any]] = []
for r in 0...10 {
    for g in 0...10 {
        for b in 0...10 {
            let w = BeautyTuning.skinWeight(r: Float(r) / 10, g: Float(g) / 10, b: Float(b) / 10)
            skinGrid.append(["r": r, "g": g, "b": b, "w": Double(w)])
        }
    }
}

var beautyTunings: [[String: Any]] = []
for (smooth, bright, clear) in [(30, 15, 20), (0, 0, 0), (100, 100, 100), (50, 50, 50), (5, 0, 0), (0, 5, 0), (0, 0, 5), (200, 150, 999), (-10, -300, -1)] {
    for scale in [1.0, 0.667, 0.5] as [Float] {
        let settings = BeautySettings(enabled: true, smooth: smooth, bright: bright, clear: clear)
        let t = settings.tuning(pixelScale: scale)
        beautyTunings.append([
            "smooth": smooth, "bright": bright, "clear": clear, "pixelScale": Double(scale),
            "isIdentity": settings.isIdentity, "tuningIdentity": t.isIdentity,
            "blurRadius": Double(t.blurRadius), "smoothBlend": Double(t.smoothBlend),
            "brightBlend": Double(t.brightBlend), "sharpness": Double(t.sharpness),
            "sharpenRadius": Double(t.sharpenRadius), "skinSharpenKeep": Double(t.skinSharpenKeep),
        ])
    }
}

let lut = BeautyTuning.makeSkinCubeData(dimension: 32)
var lutSum = 0.0
for v in lut { lutSum += Double(v) }
var lutSamples: [[String: Any]] = []
for i in stride(from: 0, to: lut.count, by: 977) {
    lutSamples.append(["index": i, "value": Double(lut[i])])
}

// MARK: - 7. 滚动物理

func springSeries(offset: Double, omega: Double, target: Double, maxOffset: Double, dt: Double, steps: Int) -> [String: Any] {
    var spring = FollowSpring(offset: CGFloat(offset), omega: CGFloat(omega))
    var offsets: [Double] = []
    var velocities: [Double] = []
    for _ in 0..<steps {
        spring.step(to: CGFloat(target), dt: dt, maxOffset: CGFloat(maxOffset))
        offsets.append(Double(spring.offset))
        velocities.append(Double(spring.velocity))
    }
    return [
        "offset": offset, "omega": omega, "target": target, "maxOffset": maxOffset, "dt": dt, "steps": steps,
        "offsets": offsets, "velocities": velocities,
        "settled": spring.isSettled(at: CGFloat(target)),
    ]
}

let springConfigs: [(Double, Double, Double, Double, Double, Int)] = [
    (0, 20, 180, 2000, 1.0 / 120.0, 240),
    (0, 20, 300, 2000, 1.0 / 120.0, 60),
    (90, 20, 500, 100, 1.0 / 120.0, 200),
    (10, 20, -80, 100, 1.0 / 120.0, 200),
    (0, 20, 100, 1000, 5.0, 1),
    (500, 20, 500, 100, 1.0 / 120.0, 10),
    (-50, 20, 0, 100, 1.0 / 120.0, 10),
    (0, 12, 180, 2000, 1.0 / 60.0, 120),
    (40, 35, 40.02, 1000, 1.0 / 60.0, 1),
]

var springs: [[String: Any]] = []
for (o, w, t, m, dt, n) in springConfigs {
    springs.append(springSeries(offset: o, omega: w, target: t, maxOffset: m, dt: dt, steps: n))
}

var targets: [[String: Any]] = []
for line in [0, 1, 3, 5, 6, 100] {
    for progress in [0.0, 0.25, 0.5, 1.0, -0.5, 1.5] {
        for (lh, anchor, maxOff) in [(52.0, 160.0, 10000.0), (52.5, 140.0, 10000.0), (52.0, 160.0, 300.0), (40.0, 100.0, 0.0)] {
            let v = ScrollTarget.continuousOffset(line: line, progress: CGFloat(progress), lineHeight: CGFloat(lh), anchorY: CGFloat(anchor), maxOffset: CGFloat(maxOff))
            targets.append(["line": line, "progress": progress, "lineHeight": lh, "anchorY": anchor, "maxOffset": maxOff, "value": Double(v)])
        }
    }
}

var anchorLines: [[String: Any]] = []
for offset in [-500.0, -10.0, 0.0, 50.0, 140.0, 200.0, 1000.0, 999999.0, 156.0, 156.0 + 52.0 * 3] {
    for lineHeight in [52.0, 52.5, 0.0, -1.0] {
        for lineCount in [40, 20, 0] {
            let v = ScrollTarget.anchorLine(offset: CGFloat(offset), anchorY: 140, lineHeight: CGFloat(lineHeight), lineCount: lineCount)
            anchorLines.append(["offset": offset, "anchorY": 140.0, "lineHeight": lineHeight, "lineCount": lineCount, "value": v])
        }
    }
}

// MARK: - 汇总输出

let root: [String: Any] = [
    "version": 1,
    "generator": "packages/cue_engine/tool/golden_dump/main.swift (Swift CueCore)",
    "normalize": normalizeInputs.map { ["in": $0, "out": TextNormalizer.normalize($0)] },
    "pinyin": pinyinChars.map { ["ch": $0, "key": PhoneticKey.pinyinKey(of: $0)] },
    "looseKeys": ["zhi", "chi", "shi", "zi", "zhuang", "shuang", "chuang", "cueline", "zhang", "chang"].map {
        ["key": $0, "loose": PhoneticKey.looseKey(from: $0)]
    },
    "scripts": scriptEntries,
    "follow": followCases,
    "lineBreaks": lineBreakEntries,
    "beauty": [
        "skinGrid": skinGrid,
        "tunings": beautyTunings,
        "lutDim": 32,
        "lutSum": lutSum,
        "lutSamples": lutSamples,
    ],
    "scroll": [
        "springs": springs,
        "targets": targets,
        "anchorLines": anchorLines,
    ],
]

let outPath: String = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "cuecore_golden.json"
let data = try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])
try data.write(to: URL(fileURLWithPath: outPath))

print("golden written: \(outPath)")
print("  normalize \(normalizeInputs.count), pinyin \(pinyinChars.count), scripts \(scriptSamples.count)")
print("  follow cases \(followCases.count), lineBreak cases \(lineBreakEntries.count), skinGrid \(skinGrid.count)")
print("  springs \(springs.count), targets \(targets.count), anchorLines \(anchorLines.count), lutSum \(lutSum)")
