import 'package:cue_engine/cue_engine.dart';
import 'package:test/test.dart';

/// Phase 3（P0）跟读正确性：统一下标口径的 token 域行为测试。
/// （移植自 CueCore/FollowMatcherTokenDomainTests.swift）
///
/// 口径：`engine.cursor` 是 `ScriptIndex.tokens` 的下标；稿件侧键取 `ScriptIndex.tokenKeys`，
/// 识别侧键取 `FollowMatcher.keys(累积转写)`——两者走同一个分词器。
/// 覆盖：英文单词、数字/年份、中英混排、纯中文回归、插话等待、跳读找回。

/// 模拟 App 层接线：稿件侧 = ScriptIndex.tokenKeys，识别侧 = FollowMatcher.keys(累积转写)
int follow(int cursor, String scriptText, String heardText) {
  final index = ScriptIndex(scriptText);
  return FollowMatcher.follow(
    cursor: cursor,
    script: index.tokenKeys,
    heard: FollowMatcher.keys(heardText),
  );
}

void main() {
  // MARK: - 键序列口径

  test('testTokenKeysAlignWithTokensAndHeardKeys — 稿件侧 tokenKeys 与 tokens 一一对应；识别侧同口径', () {
    const text = '欢迎使用 CueLine 2026 提词器';
    final index = ScriptIndex(text);
    expect(index.tokenKeys.length, index.tokens.length);
    expect(index.tokenKeys, [for (final t in index.tokens) t.key]);
    expect(
      index.tokenKeys,
      ['huan', 'ying', 'shi', 'yong', 'cueline', 'er', 'ling', 'er', 'liu', 'ti', 'ci', 'qi'],
    );
    // 识别侧同一段文本必须得到完全相同的键序列
    expect(FollowMatcher.keys(text), index.tokenKeys);

    // 英文单词：整词 1 token = 1 键
    expect(FollowMatcher.keys('CueLine'), ['cueline']);
    expect(ScriptIndex('CueLine').tokens.length, 1);

    // 数字：逐位转中文读法；「2026」与「二零二六」同键
    expect(FollowMatcher.keys('2026'), ['er', 'ling', 'er', 'liu']);
    expect(FollowMatcher.keys('2026'), FollowMatcher.keys('二零二六'));
  });

  // MARK: - 英文单词

  test('testEnglishWordKeepsCursorInTokenDomain — 英文单词 1 token，游标不被按字符数键带偏', () {
    const script = '今天给大家介绍一款全新的提词工具，它的名字叫 CueLine，它最核心的能力是听懂你读到了哪里。';
    final index = ScriptIndex(script);
    expect(index.tokens.length, 38);

    // 读到「……叫 CueLine」
    var cursor = follow(0, script, '今天给大家介绍一款全新的提词工具它的名字叫CueLine');
    expect(cursor, 22, reason: '游标应停在 CueLine 这个 token 之后');
    if (cursor > 0 && cursor <= index.tokens.length) {
      expect(index.tokens[cursor - 1].key, 'cueline', reason: '游标前一 token 必须是 CueLine 整词');
    }

    // 继续读完
    cursor = follow(cursor, script, '今天给大家介绍一款全新的提词工具它的名字叫CueLine它最核心的能力是听懂你读到了哪里');
    expect(cursor, index.tokens.length, reason: '英文单词后续读应跟到稿末');
  });

  test('testMatcherCursorFeedsEngineSetCursorAsTokenIndex — Matcher 的 cursor 直接喂给 FollowEngine.setCursor', () {
    const script = '今天给大家介绍一款全新的提词工具，它的名字叫 CueLine，它最核心的能力是听懂你读到了哪里。';
    final index = ScriptIndex(script);
    final engine = FollowEngine(script);
    final heard = FollowMatcher.keys('今天给大家介绍一款全新的提词工具它的名字叫CueLine');
    final newCursor = FollowMatcher.follow(cursor: engine.cursor, script: index.tokenKeys, heard: heard);
    engine.setCursor(newCursor);
    expect(engine.cursor, 22);
    if (engine.cursor > 0 && engine.cursor <= index.tokens.length) {
      expect(index.tokens[engine.cursor - 1].key, 'cueline',
          reason: 'engine.cursor 是 token 下标：它的前一格必须正好是 CueLine');
    }
    expect(engine.cursor, lessThanOrEqualTo(index.tokens.length));
  });

  // MARK: - 数字 / 年份

  test('testDigitsYearFollowsInBothReadings — 稿件「2026」↔ 识别「二零二六」/「2026」都能逐位对上', () {
    const script = '活动到2026年结束。';
    final index = ScriptIndex(script);
    expect(index.tokens.length, 10);

    // 识别给中文数字读法「二零二六」
    var cursor = follow(0, script, '活动到二零二六');
    expect(cursor, 7, reason: '「二零二六」应匹配到稿件「2026」的 4 个数字 token 之后');
    cursor = follow(cursor, script, '活动到二零二六年结束');
    expect(cursor, index.tokens.length, reason: '读完「年结束」应到稿末');

    // 识别给阿拉伯数字「2026」且结尾停在数字上
    var cursorArabic = follow(0, script, '活动到2026');
    expect(cursorArabic, 7, reason: '阿拉伯数字「2026」应逐位匹配稿件「2026」，游标 = 7');
    cursorArabic = follow(cursorArabic, script, '活动到2026年结束');
    expect(cursorArabic, index.tokens.length);

    // 识别给阿拉伯数字「2026」也能对上
    final cursor2 = follow(0, script, '活动到2026年结束');
    expect(cursor2, index.tokens.length);

    // 反向：稿件写中文数字、识别给阿拉伯数字
    const scriptCN = '活动到二零二六年结束。';
    final cursor3 = follow(0, scriptCN, '活动到2026年结束');
    expect(cursor3, ScriptIndex(scriptCN).tokens.length);
  });

  // MARK: - 中英混排

  test('testMixedChineseEnglishDigitsFollow — 中英混排逐段推进，游标始终是 token 下标', () {
    const script = '欢迎使用 CueLine 2026 提词器，感谢收看。';
    final index = ScriptIndex(script);
    expect(index.tokens.length, 16);

    var cursor = follow(0, script, '欢迎使用CueLine');
    expect(cursor, 5, reason: '「欢迎使用 CueLine」后游标 = 5（CueLine 是第 5 个 token）');

    cursor = follow(cursor, script, '欢迎使用CueLine2026');
    expect(cursor, 9, reason: '数字 2026 占 4 个 token（逐位），游标 = 9');

    cursor = follow(cursor, script, '欢迎使用CueLine2026提词器感谢收看');
    expect(cursor, index.tokens.length, reason: '读完中英混排稿应到稿末');

    // 识别把 2026 念成「二零二六」：同样跟得上
    final cursor2 = follow(0, script, '欢迎使用CueLine二零二六提词器感谢收看');
    expect(cursor2, index.tokens.length);
  });

  // MARK: - 纯中文回归

  test('testPureChineseRegression — 纯中文逐字推进语义不变', () {
    const script = '大家好欢迎来到今天的节目';
    final index = ScriptIndex(script);
    expect(index.tokenKeys, [
      'da', 'jia', 'hao', 'huan', 'ying', 'lai', 'dao', //
      'jin', 'tian', 'de', 'jie', 'mu',
    ]);

    var cursor = follow(0, script, '大家');
    expect(cursor, 0, reason: '2 字不够 3 字门槛，不应推进');
    cursor = follow(cursor, script, '大家好');
    expect(cursor, 3);
    cursor = follow(cursor, script, '大家好欢迎');
    expect(cursor, 5);
    cursor = follow(cursor, script, '大家好欢迎来到');
    expect(cursor, 7);
  });

  // MARK: - 插话原地等待 / 跳读找回 不回归（混排稿件）

  test('testImprovHoldsThenResumesWithEnglishToken — 插话原地等待，说回原稿从当前 token 继续', () {
    const script = '大家好欢迎使用CueLine提词器';
    final index = ScriptIndex(script);
    expect(index.tokens.length, 11);

    var cursor = follow(0, script, '大家好');
    expect(cursor, 3);
    cursor = follow(cursor, script, '大家好欢迎');
    expect(cursor, 5, reason: '「大家好欢迎」= 5 个 token，游标 = 5');

    // 即兴 4 字：对不上稿子 → 原地等待
    cursor = follow(cursor, script, '大家好欢迎嗯这个那个');
    expect(cursor, 5, reason: '插话内容对不上稿子，应原地等待');

    // 说回原稿「使用 CueLine」→ 续接到 CueLine 之后
    cursor = follow(cursor, script, '大家好欢迎嗯这个那个使用CueLine');
    expect(cursor, 8, reason: '说回原稿应续接到 CueLine 这个 token 之后');
    if (cursor > 0 && cursor <= index.tokens.length) {
      expect(index.tokens[cursor - 1].key, 'cueline');
    }
  });

  test('testSkipReanchorWithEnglishToken — 跳读（含英文单词）仍能找回位置', () {
    const script = '大家好欢迎使用CueLine提词器今天我们讲第一个要点感谢收看我们下期再见';
    final index = ScriptIndex(script);
    expect(index.tokens.length, 31);

    var cursor = follow(0, script, '大家好');
    expect(cursor, 3);

    // 跳过中间整段，直接读最后一句
    cursor = follow(cursor, script, '大家好感谢收看我们下期再见');
    expect(cursor, 31, reason: '跳读后应重锚定到稿件末尾的最后一句');
    expect(cursor, greaterThan(index.tokens.length - 8));
  });

  test('testNoiseDoesNotAdvanceInTokenDomain — 噪声不推进（token 域）', () {
    const script = '大家好欢迎使用CueLine提词器';
    var cursor = follow(0, script, '大家好');
    expect(cursor, 3);
    cursor = follow(cursor, script, '大家好乱七八糟的东西');
    expect(cursor, 3, reason: '噪声内容对不上稿子，不应推进');
  });
}
