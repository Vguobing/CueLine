import 'script_index.dart';

/// 智能自动断行（待办 2）：按标点「气口」把稿件切成一口气一行的意群。
/// （移植自 `CueCore/SmartLineBreak.swift`，整数单位运算逐行对应）
///
/// 算法四步：
/// 1. 间隙分类：token 之间的 gap 里有强标点 / 弱标点 / 换行 → 断句边界；
/// 2. 意群：按边界切出 clause，累加 units（汉字 1.0，其它非空白字符 0.55；内部间隙按非 ASCII 1.0 / ASCII 0.55）；
/// 3. 合并短意群：前向合并 + 后向合并（不跨手打换行）；
/// 4. 超长意群均衡切分：切成 ceil(units / maxUnits) 段，尽量均匀。
///
/// 所有 unit 运算内部换算成「0.01 unit」的整数（1.0 → 100，0.55 → 55），避免浮点误差。
class SmartLineBreak {
  SmartLineBreak._();

  /// 强标点（句末）：。！？；… ! ? ; 以及 ASCII `.`（小数点除外）
  static const Set<int> _strongPunctuation = {
    0x3002, 0xFF01, 0xFF1F, 0xFF1B, 0x2026, // 。！？；…
    0x21, 0x3F, 0x3B, 0x2E, // ! ? ; .
  };

  /// 弱标点（气口）：，、：,:—·
  static const Set<int> _weakPunctuation = {
    0xFF0C, 0x3001, 0xFF1A, 0x2C, 0x3A, 0x2014, 0x00B7, // ，、：,:—·
  };

  /// 返回「需要在这些 token 下标之前换行」的集合（不含 0）。
  static Set<int> breakBeforeTokenIndices({
    required String rawText,
    required List<ScriptToken> tokens,
    SmartLineBreakOptions options = const SmartLineBreakOptions(),
  }) {
    final count = tokens.length;
    if (count <= 1) return <int>{};

    final maxI = _max1((options.maxUnits * 100).round());
    final minI = _max0((options.minUnits * 100).round());

    final rawLen = rawText.length;

    String gapText(int index) {
      final prevEnd = _max0(_min(tokens[index - 1].utf16End, rawLen));
      final nextStart = _max0(_min(tokens[index].utf16Start, rawLen));
      if (nextStart <= prevEnd) return '';
      return rawText.substring(prevEnd, nextStart);
    }

    // 1. 间隙分类
    final gapKinds = List<_SepKind>.filled(count, _SepKind.none);
    final gapTexts = List<String>.filled(count, '');
    for (var i = 1; i < count; i++) {
      final gap = gapText(i);
      gapTexts[i] = gap;
      gapKinds[i] = _classify(gap, tokens[i - 1].raw, tokens[i].raw);
    }

    // 2. 意群：遇到 strong / weak / newline 间隙就在该 token 前结束当前意群、开新意群
    final clauses = <_Clause>[];
    var curStart = 0;
    var curHard = false;
    final firstWeight = _tokenUnits(tokens[0].raw);
    var curWeights = <int>[firstWeight];
    var curUnits = firstWeight;

    for (var i = 1; i < count; i++) {
      final kind = gapKinds[i];
      if (kind == _SepKind.none) {
        // 意群内部间隙：非空白 → 非 ASCII 计 1.0、只含 ASCII 计 0.55；纯空白计 0
        final weight = _tokenUnits(tokens[i].raw) + _gapUnits(gapTexts[i]);
        curWeights.add(weight);
        curUnits += weight;
      } else {
        clauses.add(_Clause(curStart, curWeights, curUnits, curHard));
        curStart = i;
        curHard = kind == _SepKind.newline;
        final weight = _tokenUnits(tokens[i].raw);
        curWeights = <int>[weight];
        curUnits = weight;
      }
    }
    clauses.add(_Clause(curStart, curWeights, curUnits, curHard));

    // 3a. 前向合并：从左到右。条件：(cur < min || next < min) && cur + next <= max；
    //     hardStart 是手打换行的硬边界，不参与任何合并。
    final segments = <_Segment>[];
    var ci = 0;
    while (ci < clauses.length) {
      var cur = _Segment(clauses[ci]);
      ci += 1;
      while (ci < clauses.length) {
        final next = clauses[ci];
        if (cur.hardStart || next.hardStart) break;
        if ((cur.units < minI || next.units < minI) && cur.units + next.units <= maxI) {
          cur.appendClause(next);
          ci += 1;
        } else {
          break;
        }
      }
      segments.add(cur);
    }

    // 3b. 后向合并：仍 < min、不是 hardStart、且与上一段相加 <= max → 并入上一段。
    final merged = <_Segment>[];
    for (final seg in segments) {
      if (merged.isNotEmpty &&
          seg.units < minI &&
          !seg.hardStart &&
          merged.last.units + seg.units <= maxI) {
        merged.last.appendSegment(seg);
      } else {
        merged.add(seg);
      }
    }

    // 4. 超长段均衡切分，收集所有最终段的起始 token 下标
    final result = <int>{};
    for (final seg in merged) {
      if (seg.startToken > 0) {
        result.add(seg.startToken);
      }
      if (seg.units > maxI) {
        for (final start in _splitBoundaries(seg, maxI)) {
          if (start > 0) result.add(start);
        }
      }
    }
    return result;
  }

  // MARK: - 间隙分类

  static _SepKind _classify(String gap, String previousRaw, String nextRaw) {
    if (gap.isEmpty) return _SepKind.none;

    var hasNewline = false;
    var sawStrong = false;
    var sawWeak = false;
    // 小数点：`.` 两侧 token 的 raw 全是数字时不算标点（如 3.14）
    final decimalContext = _isAllDigits(previousRaw) && _isAllDigits(nextRaw);

    for (final scalar in gap.runes) {
      if (scalar == 0x0A || scalar == 0x0D) {
        // 按 Unicode 标量判断，覆盖 "\r\n"
        hasNewline = true;
      } else if (scalar == 0x2E) {
        if (!decimalContext) sawStrong = true;
      } else if (_strongPunctuation.contains(scalar)) {
        sawStrong = true;
      } else if (_weakPunctuation.contains(scalar)) {
        sawWeak = true;
      }
    }
    // 换行优先；强标点优先于弱标点
    if (hasNewline) return _SepKind.newline;
    if (sawStrong) return _SepKind.strong;
    if (sawWeak) return _SepKind.weak;
    return _SepKind.none;
  }

  static bool _isAllDigits(String s) {
    if (s.isEmpty) return false;
    for (final r in s.runes) {
      if (!_isDecimalDigit(r)) return false;
    }
    return true;
  }

  // MARK: - 单位权重（单位：0.01 unit）

  /// token 的 raw：CJK 汉字每字 1.0；其它非空白字符每个 0.55
  static int _tokenUnits(String raw) {
    var total = 0;
    for (final v in raw.runes) {
      if (_isWhitespaceOrNewline(v)) continue;
      if ((v >= 0x4E00 && v <= 0x9FFF) || (v >= 0x3400 && v <= 0x4DBF)) {
        total += 100;
      } else {
        total += 55;
      }
    }
    return total;
  }

  /// 意群内部间隙：纯空白 0；含非 ASCII 字符 1.0；只含 ASCII 标点 0.55
  static int _gapUnits(String gap) {
    var hasNonWhitespace = false;
    var hasNonASCII = false;
    for (final v in gap.runes) {
      if (_isWhitespaceOrNewline(v)) continue;
      hasNonWhitespace = true;
      if (v > 0x7F) hasNonASCII = true;
    }
    if (!hasNonWhitespace) return 0;
    return hasNonASCII ? 100 : 55;
  }

  // MARK: - 超长意群均衡切分

  /// 返回切出的各段起始 token 下标（不含本段首个 token）。
  static List<int> _splitBoundaries(_Segment segment, int maxI) {
    final weights = segment.weights;
    final tokenCount = weights.length;
    final total = segment.units;
    if (tokenCount <= 1 || total <= maxI) return const [];

    // k = ceil(total / max)，整数版
    final k = (total + maxI - 1) ~/ maxI;
    if (k <= 1) return const [];

    // prefix[m] = 段首到 token m 之前的累计 units
    final prefix = List<int>.filled(tokenCount + 1, 0);
    for (var i = 0; i < tokenCount; i++) {
      prefix[i + 1] = prefix[i] + weights[i];
    }

    final boundaries = <int>[];
    var prevB = 0;
    var prevCum = 0;
    for (var j = 1; j < k; j++) {
      int? bestB;
      var bestCum = -1;
      var bestMetric = 0x7FFFFFFFFFFFFFFF;

      if (prevB + 1 < tokenCount) {
        for (var b = prevB + 1; b < tokenCount; b++) {
          final cum = prefix[b];
          // 本段长度 cum − prevCum ≤ max；否则后面更长的 cum 都不合法
          if (cum - prevCum > maxI) break;
          // 剩余部分要能被剩下的 (k − j) 段装下
          if (total - cum > (k - j) * maxI) continue;

          // |cum − (total·j/k + 0.5)| 的整数等价形式（乘以 2k，避免浮点）
          final metric = (2 * k * cum - 2 * total * j - 100 * k).abs();
          if (metric < bestMetric || (metric == bestMetric && cum > bestCum)) {
            bestMetric = metric;
            bestCum = cum;
            bestB = b;
          }
        }
      }

      if (bestB != null) {
        prevB = bestB;
        prevCum = prefix[bestB];
      }
      // 没有合法边界 → 沿用上一个边界（prevB 不变）
      boundaries.add(prevB);
    }

    // 去重（沿用上一个边界会重复），换成绝对 token 下标
    final starts = <int>[];
    var last = 0;
    for (final b in boundaries) {
      if (b <= last) continue;
      starts.add(segment.startToken + b);
      last = b;
    }
    return starts;
  }

  // MARK: - 字符分类辅助

  static int _min(int a, int b) => a < b ? a : b;
  static int _max0(int a) => a > 0 ? a : 0;
  static int _max1(int a) => a > 1 ? a : 1;

  /// CharacterSet.whitespacesAndNewlines 的等价判断（Zs / Zl / Zp / 制表换行 / U+0085）
  static bool _isWhitespaceOrNewline(int v) {
    if (v == 0x20 || v == 0x85 || v == 0xA0 || v == 0x1680 || v == 0x2028 ||
        v == 0x2029 || v == 0x202F || v == 0x205F || v == 0x3000) {
      return true;
    }
    if (v >= 0x09 && v <= 0x0D) return true;
    if (v >= 0x2000 && v <= 0x200A) return true;
    return false;
  }

  /// CharacterSet.decimalDigits（Unicode Nd 类别）：常见数字区段
  static bool _isDecimalDigit(int v) {
    if (v >= 0x30 && v <= 0x39) return true;
    for (final r in _ndRanges) {
      if (v >= r[0] && v <= r[1]) return true;
    }
    return false;
  }

  static const List<List<int>> _ndRanges = [
    [0x660, 0x669], [0x6F0, 0x6F9], [0x7C0, 0x7C9], [0x966, 0x96F], [0x9E6, 0x9EF],
    [0xA66, 0xA6F], [0xAE6, 0xAEF], [0xB66, 0xB6F], [0xBE6, 0xBEF], [0xC66, 0xC6F],
    [0xCE6, 0xCEF], [0xD66, 0xD6F], [0xDE6, 0xDEF], [0xE50, 0xE59], [0xED0, 0xED9],
    [0xF20, 0xF29], [0x1040, 0x1049], [0x1090, 0x1099], [0x17E0, 0x17E9],
    [0x1810, 0x1819], [0x1946, 0x194F], [0x19D0, 0x19D9], [0x1A80, 0x1A89],
    [0x1A90, 0x1A99], [0x1B50, 0x1B59], [0x1BB0, 0x1BB9], [0x1C40, 0x1C49],
    [0x1C50, 0x1C59], [0xA620, 0xA629], [0xA8D0, 0xA8D9], [0xA900, 0xA909],
    [0xA9D0, 0xA9D9], [0xA9F0, 0xA9F9], [0xAA50, 0xAA59], [0xABF0, 0xABF9],
    [0xFF10, 0xFF19], [0x104A0, 0x104A9], [0x10D30, 0x10D39], [0x11066, 0x1106F],
    [0x110F0, 0x110F9], [0x11136, 0x1113F], [0x111D0, 0x111D9], [0x112F0, 0x112F9],
    [0x11450, 0x11459], [0x114D0, 0x114D9], [0x11650, 0x11659], [0x116C0, 0x116C9],
    [0x11730, 0x11739], [0x118E0, 0x118E9], [0x11950, 0x11959], [0x11C50, 0x11C59],
    [0x11D50, 0x11D59], [0x16A60, 0x16A69], [0x16B50, 0x16B59], [0x1D7CE, 0x1D7FF],
    [0x1E140, 0x1E149], [0x1E2F0, 0x1E2F9], [0x1E4F0, 0x1E4F9], [0x1E950, 0x1E959],
    [0x1FBF0, 0x1FBF9],
  ];
}

/// 断行参数
class SmartLineBreakOptions {
  /// 单行上限（中文一个字 = 1 unit）
  final double maxUnits;
  /// 短于此的意群尝试与相邻意群合并
  final double minUnits;

  const SmartLineBreakOptions({this.maxUnits = 11, this.minUnits = 4});

  @override
  bool operator ==(Object other) =>
      other is SmartLineBreakOptions &&
      other.maxUnits == maxUnits &&
      other.minUnits == minUnits;

  @override
  int get hashCode => Object.hash(maxUnits, minUnits);
}

enum _SepKind { none, weak, strong, newline }

/// 一个意群（按边界切出的最小单位）
class _Clause {
  final int startToken;
  /// 每个 token 的权重（token 本身 + 意群内部间隙），单位 0.01 unit
  final List<int> weights;
  /// weights 之和
  final int units;
  /// 手打换行后的首个意群：硬边界，不参与任何合并
  final bool hardStart;

  _Clause(this.startToken, this.weights, this.units, this.hardStart);
}

/// 合并后的段（一个或多个意群）
class _Segment {
  final int startToken;
  final List<int> weights;
  int units;
  final bool hardStart;

  _Segment(_Clause clause)
      : startToken = clause.startToken,
        weights = List<int>.of(clause.weights),
        units = clause.units,
        hardStart = clause.hardStart;

  void appendClause(_Clause clause) {
    weights.addAll(clause.weights);
    units += clause.units;
  }

  void appendSegment(_Segment segment) {
    weights.addAll(segment.weights);
    units += segment.units;
  }
}
