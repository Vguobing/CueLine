import 'package:characters/characters.dart';

import 'phonetic_key.dart';
import 'text_normalizer.dart';

/// 对齐的基本单元：中文按字，英文按单词（移植自 `CueCore/ScriptToken.swift`）。
/// - `raw`: 原文显示片段（用于 UI 高亮与滚动定位）
/// - `key`: 主音近键（中文=无声调拼音；英文=小写单词），这是「听得错但定位不错」的关键
/// - `looseKey`: 宽松键（zh/ch/sh 折叠为 z/c/s 等），容忍口音与近音字
/// - `utf16Start` / `utf16End`: token 在原始字符串中的 UTF-16 范围（Dart String 下标即 UTF-16 码元）
class ScriptToken {
  final String raw;
  final String key;
  final String looseKey;
  final int utf16Start;
  final int utf16End;

  const ScriptToken({
    required this.raw,
    required this.key,
    required this.looseKey,
    required this.utf16Start,
    required this.utf16End,
  });

  int get utf16Length => utf16End - utf16Start;

  @override
  bool operator ==(Object other) =>
      other is ScriptToken &&
      other.raw == raw &&
      other.key == key &&
      other.looseKey == looseKey &&
      other.utf16Start == utf16Start &&
      other.utf16End == utf16End;

  @override
  int get hashCode => Object.hash(raw, key, looseKey, utf16Start, utf16End);

  @override
  String toString() => 'ScriptToken($raw=$key @$utf16Start..$utf16End)';
}

/// 一份稿件的预计算索引：分词 + 音近键 + UI 定位映射。加载时构建一次。
/// （移植自 `CueCore/ScriptIndex`）
class ScriptIndex {
  final String rawText;
  final List<ScriptToken> tokens;

  /// token 级主键序列（与 `tokens` 一一对应，下标即 token 下标）。
  /// FollowMatcher 的稿件侧输入就是它：中文逐字、英文整词、数字逐位都是 1 token = 1 键。
  final List<String> tokenKeys;

  /// 每个分段（空行分隔）对应的 token 下标范围 `[start, end)`，用于分段跳转
  final List<({int start, int end})> paragraphs;

  ScriptIndex(String rawText)
      : this._(rawText, tokenize(rawText));

  ScriptIndex._(this.rawText, this.tokens)
      : tokenKeys = [for (final t in tokens) t.key],
        paragraphs = _computeParagraphs(tokens, rawText);

  /// 分词：归一化后的文本中，汉字逐字成 token，连续拉丁字母成一个词 token。
  /// 同时记录 token 在【原始字符串】中的 UTF-16 范围（UI 直接用原文渲染定位）。
  static List<ScriptToken> tokenize(String raw) {
    final tokens = <ScriptToken>[];
    var utf16Offset = 0;

    final latinBuf = <int>[]; // 累积英文单词的码元
    var latinStartUTF16 = 0;

    void flushLatin(int endUTF16) {
      if (latinBuf.isEmpty) return;
      final word = String.fromCharCodes(latinBuf);
      final key = word.toLowerCase();
      tokens.add(ScriptToken(
        raw: word,
        key: key,
        looseKey: PhoneticKey.looseKey(key),
        utf16Start: latinStartUTF16,
        utf16End: endUTF16,
      ));
      latinBuf.clear();
    }

    for (final cluster in raw.characters) {
      // 逐字素簇处理（emoji、组合字符安全）；Dart String.length 即 UTF-16 码元数
      final clusterStartUTF16 = utf16Offset;
      utf16Offset += cluster.length;

      final normCluster = TextNormalizer.normalize(cluster);

      if (normCluster.isEmpty) {
        // 标点/符号：分隔符。中断英文词累积。
        flushLatin(clusterStartUTF16);
        continue;
      }

      for (final v in normCluster.runes) {
        if (v == 0x20) {
          flushLatin(clusterStartUTF16);
        } else if ((v >= 0x4E00 && v <= 0x9FFF) || (v >= 0x3400 && v <= 0x4DBF)) {
          flushLatin(clusterStartUTF16);
          final key = PhoneticKey.pinyinKey(String.fromCharCode(v));
          tokens.add(ScriptToken(
            raw: cluster,
            key: key,
            looseKey: PhoneticKey.looseKey(key),
            utf16Start: clusterStartUTF16,
            utf16End: utf16Offset,
          ));
        } else {
          // 拉丁字母：累积成词
          if (latinBuf.isEmpty) {
            latinStartUTF16 = clusterStartUTF16;
          }
          latinBuf.add(v);
        }
      }
    }
    flushLatin(utf16Offset);
    return tokens;
  }

  /// 分段：按原文空行（连续两个换行）切分，返回各段覆盖的 token 下标范围
  static List<({int start, int end})> _computeParagraphs(
      List<ScriptToken> tokens, String rawText) {
    if (tokens.isEmpty) return const [];
    final result = <({int start, int end})>[];
    var start = 0;
    var lastEnd = tokens[0].utf16End;
    for (var i = 1; i < tokens.length; i++) {
      final tok = tokens[i];
      if (tok.utf16Start > lastEnd) {
        final gap = rawText.substring(lastEnd, tok.utf16Start);
        if (gap.contains('\n\n') || gap.contains('\r\n\r\n')) {
          result.add((start: start, end: i));
          start = i;
        }
      }
      lastEnd = tok.utf16End;
    }
    result.add((start: start, end: tokens.length));
    return result;
  }
}
