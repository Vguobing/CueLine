import 'package:cue_engine/cue_engine.dart';
import 'package:test/test.dart';

/// 文本归一化、音近键、稿件索引的基础测试（移植自 CueCore/EngineTests.swift）。
void main() {
  test('testNormalization — 归一化流水线', () {
    expect(TextNormalizer.normalize('Ｈｅｌｌｏ Ｗｏｒｌｄ！'), 'hello world');
    expect(TextNormalizer.normalize('提詞器與語音識別'), '提词器与语音识别');
    expect(TextNormalizer.normalize('到2026年结束'), '到二零二六年结束');
    expect(TextNormalizer.normalize('你好，世界！'), '你好世界');
    expect(TextNormalizer.normalize('state-of-the-art'), 'state of the art');
  });

  test('testPinyinKey — 拼音键与宽松键', () {
    expect(PhoneticKey.pinyinKey('你'), 'ni');
    expect(PhoneticKey.pinyinKey('北'), 'bei');
    expect(PhoneticKey.pinyinKey('倍'), 'bei'); // 同音
    // 宽松键：zh/ch/sh 折叠
    expect(PhoneticKey.looseKey('zhi'), 'zi');
    expect(PhoneticKey.looseKey('shi'), 'si');
  });

  test('testScriptIndex — 分段 5 段 + token 范围合法', () {
    const script = '''
大家好，欢迎来到今天的节目。

今天我们要聊一个非常有意思的话题，人工智能正在改变我们的生活。

这个方法很好，很多人都在用。

另外我还想补充一点，这个方法很好，值得我们认真对待。

感谢收看，我们下期再见。''';
    final idx = ScriptIndex(script);
    expect(idx.tokens, isNotEmpty);
    // 分段：5 段
    expect(idx.paragraphs.length, 5);
    // token 范围合法
    for (final t in idx.tokens) {
      expect(t.utf16End, lessThanOrEqualTo(script.length));
    }
  });
}
