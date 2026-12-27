import 'dart:math' as math;

import 'package:cue_engine/cue_engine.dart';
import 'package:flutter/painting.dart';

/// 文字对齐方式（显示设置面板「左 / 中 / 右」；对应 iOS `TextAlign` 枚举）
enum PrompterTextAlign {
  left('left', '左'),
  center('center', '中'),
  right('right', '右');

  const PrompterTextAlign(this.raw, this.title);
  final String raw;
  final String title;

  static PrompterTextAlign fromRaw(String? raw) {
    for (final v in values) {
      if (v.raw == raw) return v;
    }
    return left;
  }
}

/// 断行结果（对应 iOS `LineBreaker.Result`）
class LineBreakResult {
  /// 每行的 token 索引列表
  final List<List<int>> lines;

  /// 每行的显示文本（含 token 间的标点，取自原文）
  final List<String> lineTexts;

  /// token 索引 → 行号
  final List<int> lineOfToken;

  const LineBreakResult({
    required this.lines,
    required this.lineTexts,
    required this.lineOfToken,
  });
}

/// 断行器：把稿件折成屏幕行，输出「token 索引 → 行号」映射，滚动目标由此精确计算
/// （移植自 iOS `CueLine/Prompter/LineBreaker.swift`）。
/// - 宽度兜底：按测量的 token 宽度折行；宽度估算必须包含 token 之间的标点间隙。
/// - 智能自动断行（`smartBreak: true`）：先按标点「气口」切意群（`cue_engine.SmartLineBreak`），
///   再叠加宽度兜底（字号调大放不下时照常折行）。只影响显示排版，不改稿件原文。
class LineBreaker {
  LineBreaker._();

  /// 用 TextPainter 测量文本宽度（系统字体、半粗；与画布绘制同一字形口径）
  static double Function(String) textPainterMeasure(TextStyle style) {
    final cache = <String, double>{};
    return (String text) {
      final hit = cache[text];
      if (hit != null) return hit;
      final tp = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      );
      tp.layout();
      final w = tp.width;
      tp.dispose();
      cache[text] = w;
      return w;
    };
  }

  static LineBreakResult breakLines({
    required ScriptIndex script,
    required TextStyle style,
    required double maxWidth,
    bool smartBreak = false,
    double Function(String text)? measure,
  }) {
    final measureFn = measure ?? textPainterMeasure(style);
    final raw = script.rawText;
    final usable = maxWidth - 4; // 安全边距，防四舍五入溢出

    // 智能自动断行：标点气口 + 超长意群均衡切分 → 需要「在该 token 之前换行」的下标集合
    final smartBreaks = smartBreak
        ? SmartLineBreak.breakBeforeTokenIndices(
            rawText: raw,
            tokens: script.tokens,
          )
        : const <int>{};

    final tokens = script.tokens;
    final tokenWidths = <double>[];
    for (final t in tokens) {
      tokenWidths.add(math.max(measureFn(t.raw), 1.0));
    }

    // token i 与前一个 token 之间的原文间隙（通常是标点）宽度 + 是否含换行符
    final gapWidths = List<double>.filled(tokens.length, 0);
    final gapHasNewline = List<bool>.filled(tokens.length, false);
    for (var i = 0; i < tokens.length; i++) {
      final gapStart = i == 0 ? 0 : tokens[i - 1].utf16End;
      final gapEnd = tokens[i].utf16Start;
      if (gapEnd > gapStart) {
        final gap = raw.substring(gapStart, gapEnd);
        gapWidths[i] = measureFn(gap);
        // 按 Unicode 标量判换行（覆盖 "\r\n" 手打换行）
        gapHasNewline[i] = gap.runes.any((r) => r == 0x0A || r == 0x0D);
      }
    }

    final lines = <List<int>>[];
    final lineOfToken = List<int>.filled(tokens.length, 0);
    var current = <int>[];
    var currentWidth = 0.0;

    void flush() {
      if (current.isNotEmpty) lines.add(current);
      current = <int>[];
      currentWidth = 0;
    }

    for (var i = 0; i < tokens.length; i++) {
      // 用户手打的换行符：强制换行，保留原始排版
      if (gapHasNewline[i] && current.isNotEmpty) {
        flush();
      } else if (smartBreaks.contains(i) && current.isNotEmpty) {
        // 智能断行断点（标点气口 / 超长句均衡切分）：强制换行
        flush();
      }
      // 行首 token 之前的间隙（标点）既不在本行显示文本里，也不该占本行宽度
      var add = (current.isEmpty ? 0.0 : gapWidths[i]) + tokenWidths[i];
      if (currentWidth + add > usable && current.isNotEmpty) {
        flush();
        add = tokenWidths[i]; // 换行后本 token 成了行首：前导标点间隙同样不计宽
      }
      current.add(i);
      lineOfToken[i] = lines.length;
      currentWidth += add;
    }
    flush();

    final lineTexts = <String>[];
    for (final line in lines) {
      if (line.isEmpty) {
        lineTexts.add('');
        continue;
      }
      final start = tokens[line.first].utf16Start;
      final end = tokens[line.last].utf16End;
      lineTexts.add(raw.substring(start, end));
    }

    return LineBreakResult(lines: lines, lineTexts: lineTexts, lineOfToken: lineOfToken);
  }
}
