// 生成 Dart 侧所需的静态映射表（只在 macOS 上跑一次，产物已提交到 lib/src/generated/）。
//
// 用法（在 packages/cue_engine 目录）：
//   swift tool/gen_maps.swift lib/src/generated
//
// 为什么要生成：CueCore（Swift）用系统的 CoreFoundation 变换：
//   - 汉字 → 无声调拼音：CFStringTransform(kCFStringTransformMandarinLatin) + 去声调 + 小写
//   - 繁体 → 简体：StringTransform("Traditional-Simplified")
// Dart 没有内置这两张表，所以逐字跑一遍与 Swift `PhoneticKey.pinyinKey` / `TextNormalizer.normalize`
// 完全相同的逻辑，把结果固化成 Dart Map（保证 Swift↔Dart 行为一致，不依赖第三方拼音库）。

import Foundation
import CoreFoundation

// ---- 与 CueCore/Sources/CueCore/ScriptIndex.swift 完全一致的实现 ----

func stripToneMarks(_ s: String) -> String {
    let decomposed = s.decomposedStringWithCanonicalMapping
    var out = String.UnicodeScalarView()
    for scalar in decomposed.unicodeScalars {
        if scalar.value >= 0x0300 && scalar.value <= 0x036F { continue }
        out.append(scalar)
    }
    return String(out)
}

func pinyinKey(of hanzi: String) -> String {
    let mutable = NSMutableString(string: hanzi)
    CFStringTransform(mutable, nil, kCFStringTransformMandarinLatin, false)
    var key = stripToneMarks(mutable as String).lowercased()
    if key.isEmpty || key.contains(" ") {
        key = hanzi
    }
    return key
}

func traditionalToSimplified(_ s: String) -> String {
    s.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false) ?? s
}

func dartEscape(_ s: String) -> String {
    var out = ""
    for ch in s {
        switch ch {
        case "\\": out += "\\\\"
        case "'": out += "\\'"
        case "$": out += "\\$"
        case "\n": out += "\\n"
        case "\r": out += "\\r"
        case "\t": out += "\\t"
        default: out.append(ch)
        }
    }
    return out
}

let args = CommandLine.arguments
let outDir = args.count > 1 ? args[1] : "lib/src/generated"
let fm = FileManager.default
try? fm.createDirectory(atPath: outDir, withIntermediateDirectories: true)

// ---- 1. 拼音表：key -> 该读音的所有汉字 ----
var groups: [String: String] = [:]
var hanCount = 0
var fallbackCount = 0
for range in [0x4E00...0x9FFF, 0x3400...0x4DBF] {
    for v in range {
        guard let scalar = Unicode.Scalar(v) else { continue }
        let ch = String(Character(scalar))
        let key = pinyinKey(of: ch)
        hanCount += 1
        if key == ch { fallbackCount += 1 }
        groups[key, default: ""].append(ch)
    }
}

var pinyinOut = """
// GENERATED FILE — DO NOT EDIT BY HAND.
// 由 tool/gen_maps.swift 用 macOS CoreFoundation 变换生成（与 CueCore PhoneticKey.pinyinKey 同口径）。
// 汉字（U+4E00–U+9FFF、U+3400–U+4DBF）→ 无声调拼音；按读音分组存储：key → 属于该读音的所有汉字。

const Map<String, String> kPinyinGroups = {

"""
for key in groups.keys.sorted() {
    pinyinOut += "  '\(dartEscape(key))': '\(dartEscape(groups[key]!))',\n"
}
pinyinOut += "};\n"
try pinyinOut.write(toFile: "\(outDir)/pinyin_data.dart", atomically: true, encoding: .utf8)

// ---- 2. 繁转简表：只记录发生变化的字符 ----
var t2s: [String: String] = [:]
var multiChar: [String: String] = [:]
var scanned = 0
for v in 0x0020...0xFFFF {
    if v >= 0xD800 && v <= 0xDFFF { continue }
    guard let scalar = Unicode.Scalar(v) else { continue }
    let ch = String(Character(scalar))
    let s = traditionalToSimplified(ch)
    scanned += 1
    if s != ch {
        if s.count == 1 && s.unicodeScalars.count == 1 {
            t2s[ch] = s
        } else {
            multiChar[ch] = s
        }
    }
}

var t2sOut = """
// GENERATED FILE — DO NOT EDIT BY HAND.
// 由 tool/gen_maps.swift 用 macOS CoreFoundation 变换生成（与 CueCore TextNormalizer.normalize 的
// StringTransform("Traditional-Simplified") 同口径）。只收录「逐字转换会变化」的字符。

const Map<String, String> kTraditionalToSimplified = {

"""
for key in t2s.keys.sorted() {
    t2sOut += "  '\(dartEscape(key))': '\(dartEscape(t2s[key]!))',\n"
}
t2sOut += "};\n"
try t2sOut.write(toFile: "\(outDir)/t2s_data.dart", atomically: true, encoding: .utf8)

// ---- 汇总 ----
print("pinyin: \(hanCount) hanzi -> \(groups.count) keys, fallback(=原字) \(fallbackCount)")
print("t2s: scanned \(scanned), changed \(t2s.count), multi-char \(multiChar.count)")
for (k, v) in multiChar.sorted(by: { $0.key < $1.key }).prefix(20) {
    print("  multi-char: U+\(String(k.unicodeScalars.first!.value, radix: 16)) \(k) -> \(v)")
}
