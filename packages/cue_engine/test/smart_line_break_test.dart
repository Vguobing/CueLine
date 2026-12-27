import 'package:cue_engine/cue_engine.dart';
import 'package:test/test.dart';

/// 待办 2：智能自动断行（按标点气口断句）纯逻辑单测
/// （移植自 CueCore/SmartLineBreakTests.swift）。
///
/// 结果换算成「行文本」断言，口径与 App 层 LineBreaker 的 lineTexts 一致：
/// 每行 = 从该行首个 token 起点到末个 token 终点的原文子串（含 token 间标点，不含行首行尾标点）。
({List<String> texts, Set<int> breaks}) lines(
  String raw, {
  SmartLineBreakOptions options = const SmartLineBreakOptions(),
}) {
  final index = ScriptIndex(raw);
  final breaks = SmartLineBreak.breakBeforeTokenIndices(
    rawText: raw,
    tokens: index.tokens,
    options: options,
  );
  final tokens = index.tokens;
  final texts = <String>[];
  if (tokens.isNotEmpty) {
    final starts = breaks.where((b) => b > 0 && b < tokens.length).toList()..sort();
    starts.add(tokens.length);
    var start = 0;
    for (final b in starts) {
      if (b > start) {
        final lo = tokens[start].utf16Start;
        final hi = tokens[b - 1].utf16End;
        texts.add(raw.substring(lo, hi));
        start = b;
      }
    }
  }
  expect(breaks.every((b) => b > 0 && b < tokens.length), isTrue,
      reason: '断点下标必须在 1..<tokens.count 内：$breaks');
  return (texts: texts, breaks: breaks);
}

void main() {
  // MARK: - 1. 用户验证稿全文（15 行）

  test('testValidationScriptBreaksIntoFifteenLines — 用户验证稿全文 15 行', () {
    const raw = '大家好，欢迎来到自动验证环节。今天我们测试智能语音跟读功能。第一条要点，文字必须跟着声音滚动。第二条要点，加词的时候要停下来等待。第三条要点，跳读之后要自己找回位置。如果这三条都能做到，说明整条链路已经打通，可以交给用户实测。感谢观看，验证结束。';
    const expected = [
      '大家好',
      '欢迎来到自动验证环节',
      '今天我们测试智能',
      '语音跟读功能',
      '第一条要点',
      '文字必须跟着声音滚动',
      '第二条要点',
      '加词的时候要停下来等待',
      '第三条要点',
      '跳读之后要自己找回位置',
      '如果这三条都能做到',
      '说明整条链路已经打通',
      '可以交给用户实测',
      '感谢观看',
      '验证结束',
    ];
    final result = lines(raw);
    expect(result.texts, expected);
    expect(result.breaks.length, 14, reason: '15 行 → 14 个断点');
  });

  // MARK: - 2. 短意群前向合并

  test('testShortClauseMergesForward — 短意群前向合并', () {
    final result = lines('好，我们开始。');
    expect(result.texts, ['好，我们开始']);
    expect(result.breaks, isEmpty, reason: '1 行 → 0 个断点');
  });

  // MARK: - 3. 顿号列表合并成一行

  test('testDunhaoListMergesIntoOneLine — 顿号列表合并成一行', () {
    final result = lines('苹果、香蕉、橘子、西瓜、梨。');
    expect(result.texts, ['苹果、香蕉、橘子、西瓜、梨']);
    expect(result.breaks, isEmpty);
  });

  // MARK: - 4. 超长无标点句均衡切分

  test('testLongUnpunctuatedFifteenSplits8Plus7 — 15 字均衡切成 8+7', () {
    // 15 字，k=2，target=15/2+0.5=8.0 → 合法边界 cum=8 正中 → 8+7
    const raw = '一二三四五六七八九十甲乙丙丁戊';
    expect(raw.length, 15);
    final result = lines(raw);
    expect(result.texts, ['一二三四五六七八', '九十甲乙丙丁戊']);
    expect(result.breaks, {8});
  });

  test('testFourteenCharTieTakesLargerCum — 14 字并列取较大的 8 → 8+6', () {
    // 14 字，k=2，target=7.5 → cum=7 与 cum=8 并列 → 取较大的 8 → 8+6
    const raw = '一二三四五六七八九十甲乙丙丁';
    expect(raw.length, 14);
    final result = lines(raw);
    expect(result.texts, ['一二三四五六七八', '九十甲乙丙丁']);
    expect(result.breaks, {8});
  });

  test('testTwentyTwoCharOnlyLegalSplit11Plus11 — 22 字唯一合法边界 11+11', () {
    // 22 字，k=2，target=11.5 → 合法边界只有 cum=11 → 11+11
    const raw = '一二三四五六七八九十子丑寅卯辰巳午未申酉戌亥';
    expect(raw.length, 22);
    final result = lines(raw);
    expect(result.texts, ['一二三四五六七八九十子', '丑寅卯辰巳午未申酉戌亥']);
    expect(result.breaks, {11});
  });

  // MARK: - 5. 手打换行：硬边界，不跨行合并

  test('testManualNewlineIsHardBoundary — 手打换行：硬边界，不跨行合并', () {
    // 基本：手打换行强制断行
    final basic = lines('你好\n大家好');
    expect(basic.texts, ['你好', '大家好']);
    expect(basic.breaks, {2});

    // 不跨换行合并：2 + 5 = 7 ≤ 11，但中间有手打换行 → 仍是 2 行
    final noCross = lines('好的\n我们开始吧');
    expect(noCross.texts, ['好的', '我们开始吧']);
    expect(noCross.breaks, {2});

    // hardStart（换行后首个意群）不参与任何合并：后面跟一个短意群也不并
    final noForward = lines('我们开始\n好');
    expect(noForward.texts, ['我们开始', '好']);
    expect(noForward.breaks, {4});
  });

  // MARK: - 6. 后向合并（同一手打行内的拖尾短意群）

  test('testBackwardMergeAbsorbsShortTailWithinManualLine — 后向合并吸收拖尾短意群', () {
    // 换行后：欢迎(2, hardStart) ， 好(1)
    // 前向合并对 hardStart 不生效；后向合并把短尾「好」并入同一行的「欢迎」→ 1 行「欢迎，好」
    final result = lines('我们开始\n欢迎，好。');
    expect(result.texts, ['我们开始', '欢迎，好']);
    expect(result.breaks, {4});

    // 更长的拖尾：开头(2) \n 我们开始(4, hardStart) ， 好(1) → 好 并入 我们开始
    final tail = lines('开头\n我们开始，好。');
    expect(tail.texts, ['开头', '我们开始，好']);
    expect(tail.breaks, {2});
  });

  // MARK: - 7. 小数点不误断

  test('testDecimalPointIsNotPunctuation — 小数点不误断', () {
    // 3.14 的小数点不算句末标点 → 整句 1 行，不在 3 与 14 之间断
    final pi = lines('圆周率是3.14左右');
    expect(pi.texts, ['圆周率是3.14左右']);
    expect(pi.breaks, isEmpty);

    // 对照：两侧不是数字时，ASCII `.` 是强标点 → 断行
    //（两侧各 5 字 ≥ minUnits，不会被合并规则吞掉，断点稳定保留）
    final sentence = lines('这是第一句.这是第二句');
    expect(sentence.texts, ['这是第一句', '这是第二句']);
    expect(sentence.breaks, {5});
  });

  // MARK: - 8. 英文按逗号气口断行

  test('testEnglishSentenceBreaksBeforeWelcome — 英文按逗号气口断行', () {
    const raw = 'Hello everyone, welcome to the show.';
    final index = ScriptIndex(raw);
    final breaks = SmartLineBreak.breakBeforeTokenIndices(rawText: raw, tokens: index.tokens);
    expect(breaks, {2}, reason: '断点在第 3 个 token（下标 2）welcome 之前');
    expect(index.tokens[2].raw.toLowerCase(), 'welcome');

    final result = lines(raw);
    expect(result.texts, ['Hello everyone', 'welcome to the show']);
  });

  // MARK: - 9. 空文本 / 单 token

  test('testEmptyAndSingleTokenReturnEmptySet — 空文本 / 单 token 返回空集', () {
    final empty = ScriptIndex('');
    expect(SmartLineBreak.breakBeforeTokenIndices(rawText: '', tokens: empty.tokens), isEmpty);

    final single = ScriptIndex('好');
    expect(single.tokens.length, 1);
    expect(SmartLineBreak.breakBeforeTokenIndices(rawText: '好', tokens: single.tokens), isEmpty);

    // 纯标点 / 纯空白也没有 token
    final punctOnly = ScriptIndex('，。！ ');
    expect(SmartLineBreak.breakBeforeTokenIndices(rawText: '，。！ ', tokens: punctOnly.tokens), isEmpty);
  });

  // MARK: - 10. 自定义 Options(maxUnits: 6) 切得更碎

  test('testCustomMaxUnitsSplitsMoreFinely — 自定义 maxUnits: 6 切得更碎', () {
    const raw = '文字必须跟着声音滚动。';
    final normal = lines(raw);
    expect(normal.texts, ['文字必须跟着声音滚动'], reason: '默认上限 11：10 字整句 1 行');

    final fine = lines(raw, options: const SmartLineBreakOptions(maxUnits: 6));
    // 10 字，max=6 → k=2，target=5.5，合法 cum ∈ [4,6]，3 个里 5/6 并列差 0.5 → 取较大 6 → 6+4
    expect(fine.texts, ['文字必须跟着', '声音滚动']);
    expect(fine.breaks, {6});
  });
}
