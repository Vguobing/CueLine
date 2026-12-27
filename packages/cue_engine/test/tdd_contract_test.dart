import 'package:cue_engine/cue_engine.dart';
import 'package:test/test.dart';

/// TDD 契约测试（移植自 CueCore/TDDContractTests.swift 的 TDD-3）：
/// 工具按钮「一键置顶 / 一键到尾 / 重置」对应的引擎状态必须可观测。
const script = '''
大家好，欢迎来到今天的节目。
今天我们要聊一个非常有意思的话题，人工智能正在改变我们的生活。
这个方法很好，很多人都在用。
另外我还想补充一点，这个方法很好，值得我们认真对待。
感谢收看，我们下期再见。''';

void main() {
  test('testTDD3_ManualJumpAndResetAreEffective — 一键置顶 / 一键到尾 / 重置 的状态可观测', () {
    final engine = FollowEngine(script);
    final idx = ScriptIndex(script);
    expect(idx.tokens.length, greaterThan(50));

    engine.takeover(cursor: idx.tokens.length, currentCumulative: '');
    expect(engine.cursor, idx.tokens.length, reason: '一键到尾必须把游标置到末尾');
    expect(engine.state, FollowState.finished);

    engine.takeover(cursor: 0, currentCumulative: '');
    expect(engine.cursor, 0, reason: '一键置顶必须把游标置到开头');

    engine.reset();
    expect(engine.cursor, 0, reason: '重置必须把游标归零');
    expect(engine.state, FollowState.waiting);
  });
}
