import 'dart:math' as math;

import 'script_index.dart';

/// 极简跟读对齐器：拼音键 + 局部匹配 + 单调前进 + 跳段找回。
/// （移植自 `CueCore/FollowMatcher.swift`，行为逐行对应）
///
/// 只取识别结果的尾部几个字做匹配，行为简单可预测。「插话原地等待」是隐式的：
/// 插话内容对不上稿子，三个步骤都不命中，cursor 原地不动。
///
/// 下标口径：`follow` 的输入/输出全部是 **token 下标**
/// （中文逐字 1 token、英文单词整词 1 token、数字逐位 1 token）。
/// 稿件侧键取 `ScriptIndex.tokenKeys`，识别侧键取 `keys(_)`——同一分词器。
class FollowMatcher {
  FollowMatcher._();

  /// 文本 → token 级拼音键（与稿件同一分词口径）：汉字逐字转无声调拼音；英文整词小写；
  /// 独立数字逐位转中文读法；去标点。稿件侧等价于 `ScriptIndex.tokenKeys`。
  static List<String> keys(String s) =>
      [for (final t in ScriptIndex.tokenize(s)) t.key];

  /// 最长公共子序列：容忍漏字、多字。
  static int _lcs(List<String> a, List<String> b) {
    final row = List<int>.filled(b.length + 1, 0);
    for (final x in a) {
      var diag = 0;
      for (var j = 0; j < b.length; j++) {
        final up = row[j + 1];
        row[j + 1] = x == b[j] ? diag + 1 : math.max(up, row[j]);
        diag = up;
      }
    }
    return row[b.length];
  }

  static bool _equalSlice(List<String> list, int start, int end, List<String> other) {
    if (end - start != other.length) return false;
    for (var i = 0; i < other.length; i++) {
      if (list[start + i] != other[i]) return false;
    }
    return true;
  }

  /// 返回新光标（已念完的 token 数，token 下标）——返回值可直接喂给 `FollowEngine.setCursor`。
  ///
  /// - [cursor]: 当前光标（下一个未念 token 的下标）
  /// - [script]: 稿子 token 级拼音键数组（`ScriptIndex.tokenKeys`）
  /// - [heard]: 识别结果的 token 级拼音键数组（`keys(...)` 产物，全量累积即可，内部只看尾部）
  /// - [nearWindow]: 步骤 1 近处前看窗口（默认 12）
  /// - [nearMatch]: 步骤 1 近处需连续精确匹配的字数（默认 3）
  /// - [fuzzyWindow]: 步骤 2 模糊匹配前看窗口（默认 16）
  /// - [fuzzyMin]: 步骤 2 模糊匹配最低相似度（默认 0.8）
  /// - [skipLen]: 步骤 3 跳段需连续匹配的字数（默认 8）
  static int follow({
    required int cursor,
    required List<String> script,
    required List<String> heard,
    int nearWindow = 12,
    int nearMatch = 3,
    int fuzzyWindow = 16,
    double fuzzyMin = 0.8,
    int skipLen = 8,
  }) {
    if (heard.length < nearMatch || cursor >= script.length) return cursor;

    // 1. 近处连续 N 个字精确对上，马上跟（插话回来更快）
    final lastN = heard.sublist(heard.length - nearMatch);
    final near = math.min(script.length, cursor + nearWindow);
    if (near > cursor) {
      for (var e = cursor + 1; e <= near; e++) {
        if (e >= nearMatch && _equalSlice(script, e - nearMatch, e, lastN)) {
          return e;
        }
      }
    }

    // 2. 前方 fuzzyWindow 字内模糊匹配（容忍漏字/多字/同音误听）
    final tailStart = math.max(0, heard.length - skipLen);
    final tail = heard.sublist(tailStart);
    final end = math.min(script.length, cursor + fuzzyWindow);
    var best = cursor;
    var bestScore = 0.0;
    if (end > cursor) {
      for (var e = cursor + 1; e <= end; e++) {
        if (script[e - 1] != tail.last) continue;
        final part = script.sublist(math.max(0, e - tail.length), e);
        final similarity = _lcs(tail, part) / tail.length;
        final score = similarity - (e - cursor) * 0.003; // 越远扣分越多
        if (similarity >= fuzzyMin && score > bestScore) {
          best = e;
          bestScore = score;
        }
      }
    }
    if (best != cursor) return best;

    // 3. 跳段：连续 skipLen 字对上，且后文只出现一次
    if (heard.length < skipLen || script.length < cursor + skipLen) return cursor;
    final hits = <int>[];
    for (var e = cursor + skipLen; e <= script.length; e++) {
      if (_equalSlice(script, e - skipLen, e, tail)) hits.add(e);
    }
    return hits.length == 1 ? hits[0] : cursor;
  }
}
