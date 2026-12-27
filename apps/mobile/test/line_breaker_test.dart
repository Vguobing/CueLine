import 'package:cue_engine/cue_engine.dart';
import 'package:cueline/prompter/line_breaker.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

/// 每个字符宽度 = 10 的假测量（中文 / 标点一个宽度；用于精确控制折行边界）
double fakeMeasure(String text) => text.runes.length * 10.0;

LineBreakResult runBreak(
  String raw, {
  double maxWidth = 124, // usable = 120 → 每行 12 字
  bool smartBreak = false,
}) {
  return LineBreaker.breakLines(
    script: ScriptIndex(raw),
    style: const TextStyle(fontSize: 20),
    maxWidth: maxWidth,
    smartBreak: smartBreak,
    measure: fakeMeasure,
  );
}

void main() {
  test('ShortText — 短句只有一行，行文本来自原文', () {
    final r = runBreak('你好世界');
    expect(r.lines.length, 1);
    expect(r.lineTexts, ['你好世界']);
    expect(r.lineOfToken, [0, 0, 0, 0]);
  });

  test('WidthWrap — 超宽自动折行，行内 token 连续、映射完整', () {
    // 25 个 token，每行 12 个 → 3 行（12 + 12 + 1）
    final raw = List.generate(25, (i) => String.fromCharCode(0x4E00 + i)).join();
    final r = runBreak(raw, maxWidth: 124);
    expect(r.lines.map((l) => l.length).toList(), [12, 12, 1]);
    expect(r.lineTexts.length, 3);
    expect(r.lineTexts[0].length, 12);
    expect(r.lineOfToken.length, 25);
    expect(r.lineOfToken[0], 0);
    expect(r.lineOfToken[11], 0);
    expect(r.lineOfToken[12], 1);
    expect(r.lineOfToken[24], 2);
  });

  test('ManualNewline — 手打换行强制换行（行文本取自 token 起止，与 iOS 同口径）', () {
    final r = runBreak('第一行。\n第二行', maxWidth: 400);
    expect(r.lines.length, 2);
    // 句号在 token 之间的 gap 里：末尾标点不入行文本（iOS LineBreaker 同口径，golden 对拍一致）
    expect(r.lineTexts[0], '第一行');
    expect(r.lineTexts[1], '第二行');
    expect(r.lineOfToken[2], 0); // 第一行 三 token
    expect(r.lineOfToken[3], 1);
  });

  test('CRLF — 回车换行同样强制换行', () {
    final r = runBreak('甲甲甲\r\n乙乙乙', maxWidth: 400);
    expect(r.lines.length, 2);
    expect(r.lineTexts, ['甲甲甲', '乙乙乙']);
  });

  test('SmartBreak — 标点气口处优先换行（同样宽度，断行位置不同）', () {
    // 16 字：不开智能 → 按宽度满行切（11/6：第 7 个 token 前的「，」计入本行宽度）；
    // 开智能 → 在「，」气口断成两个意群（6/10）
    const raw = '今天天气不错，我们一起去公园散步吧。';
    final plain = runBreak(raw, maxWidth: 124, smartBreak: false);
    final smart = runBreak(raw, maxWidth: 124, smartBreak: true);
    expect(plain.lines.map((l) => l.length).toList(), [11, 5]);
    expect(smart.lines.map((l) => l.length).toList(), [6, 10]);
    expect(smart.lineTexts[0], '今天天气不错');
  });

  test('PunctuationGap — token 间标点计入本行宽度；折行后行首不带前导标点、不占宽', () {
    // usable = 119-4 = 115：10 字（100）+ '，'(10) + 第 11 字(10) = 120 > 115 → 第 11 字换行
    const raw = '一二三四五六七八九十，十一二三四五六七八九十';
    final r = runBreak(raw, maxWidth: 119);
    expect(r.lines[0].length, 10);
    expect(r.lines[1].first, 10, reason: '第 11 个字（索引 10）换到第二行');
    expect(r.lineTexts[0], '一二三四五六七八九十');
    expect(r.lineTexts[1].startsWith('，'), false, reason: '换行处的标点不落到下一行行首');
    // 同样内容不带逗号：100 + 10 = 110 ≤ 115 → 能放 11 个字，说明逗号确实计入了本行宽度
    final noComma = runBreak('一二三四五六七八九十十一二三四五六七八九十', maxWidth: 119);
    expect(noComma.lines[0].length, 11);
  });

  test('WideCharacterFallback — 单个超宽 token 独占一行（不死循环）', () {
    final r = LineBreaker.breakLines(
      script: ScriptIndex('甲乙丙'),
      style: const TextStyle(fontSize: 20),
      maxWidth: 60, // usable = 56 < 单字 100
      measure: (t) => t.runes.length * 100.0,
    );
    expect(r.lines.length, 3);
    expect(r.lineTexts, ['甲', '乙', '丙']);
  });
}
