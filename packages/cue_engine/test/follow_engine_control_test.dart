import 'package:cue_engine/cue_engine.dart';
import 'package:test/test.dart';

/// FollowEngine 控制/诊断接口行为测试（移植自 CueCore/FollowEngineControlTests.swift）：
/// setCursor / takeover / reset / diagnostics / 静音冻结阈值。
const script = '大家好，欢迎来到今天的节目。今天我们要聊一个非常有意思的话题。';

void main() {
  // MARK: - setCursor

  test('testSetCursorAdvancesCursorAndState — 正常推进：cursor 更新、状态转跟随中、事件为推进', () {
    final engine = FollowEngine(script);
    expect(engine.cursor, 0);
    expect(engine.state, FollowState.waiting);

    engine.setCursor(5);
    expect(engine.cursor, 5);
    expect(engine.state, FollowState.following);

    final d = engine.diagnostics();
    expect(d.cursor, 5);
    expect(d.state, FollowState.following);
    expect(d.events.last.kind, EngineEventKind.advance);
    expect(d.events.last.from, 0);
    expect(d.events.last.to, 5);
  });

  test('testSetCursorClampsToValidTokenRange — 边界夹取与状态', () {
    final engine = FollowEngine(script);
    final n = engine.script.tokens.length;
    expect(n, greaterThan(0));

    engine.setCursor(-100);
    expect(engine.cursor, 0);

    engine.setCursor(n + 999);
    expect(engine.cursor, n);
    expect(engine.state, FollowState.finished);
    expect(engine.diagnostics().state, FollowState.finished);

    engine.setCursor(3);
    expect(engine.cursor, 3);
    expect(engine.state, FollowState.following);
    expect(engine.diagnostics().cursor, 3);
  });

  // MARK: - takeover

  test('testTakeoverClampsAndUpdatesState — 夹取并更新状态，事件为手动接管', () {
    final engine = FollowEngine(script);
    final n = engine.script.tokens.length;

    engine.takeover(cursor: 7, currentCumulative: '');
    expect(engine.cursor, 7);
    expect(engine.state, FollowState.following);
    expect(engine.diagnostics().events.last.kind, EngineEventKind.manual);
    expect(engine.diagnostics().events.last.from, 0);
    expect(engine.diagnostics().events.last.to, 7);

    engine.takeover(cursor: n + 50, currentCumulative: '');
    expect(engine.cursor, n);
    expect(engine.state, FollowState.finished);

    engine.takeover(cursor: -5, currentCumulative: '');
    expect(engine.cursor, 0);
    expect(engine.state, FollowState.following);
    expect(engine.diagnostics().events.last.kind, EngineEventKind.manual);
    expect(engine.diagnostics().events.last.from, n);
    expect(engine.diagnostics().events.last.to, 0);
  });

  // MARK: - reset

  test('testResetReturnsToStartAndWaiting — 任意位置 reset 后归零并等待', () {
    final engine = FollowEngine(script);
    engine.setCursor(10);
    expect(engine.state, FollowState.following);

    engine.reset();
    expect(engine.cursor, 0);
    expect(engine.state, FollowState.waiting);
    final d = engine.diagnostics();
    expect(d.cursor, 0);
    expect(d.state, FollowState.waiting);
    expect(d.events.last.kind, EngineEventKind.reset);
    expect(d.events.last.from, 0);
    expect(d.events.last.to, 0);
  });

  // MARK: - diagnostics

  test('testDiagnosticsSnapshotMatchesEngineState — 快照与引擎状态一致，初态无事件', () {
    final engine = FollowEngine(script);
    final n = engine.script.tokens.length;
    expect(n, ScriptIndex(script).tokens.length);
    expect(n, FollowMatcher.keys(script).length);

    final d0 = engine.diagnostics(now: DateTime.fromMillisecondsSinceEpoch(0));
    expect(d0.cursor, 0);
    expect(d0.state, FollowState.waiting);
    expect(d0.scriptTokenCount, n);
    expect(d0.events, isEmpty);
    expect(d0.silent, isTrue, reason: '无语音输入时 silent 为 true');
    expect(d0.lagMs, 0);

    engine.setCursor(4);
    final d1 = engine.diagnostics(now: DateTime.fromMillisecondsSinceEpoch(0));
    expect(d1.cursor, engine.cursor);
    expect(d1.state, engine.state);
    expect(d1.cursor, 4);
    expect(d1.events.length, 1);
  });

  test('testDiagnosticsEventsAreCappedToMostRecent — 内部最多 200 条，快照只返回最近 50 条', () {
    final engine = FollowEngine(script);
    for (var i = 0; i < 250; i++) {
      engine.setCursor(i % 9);
    }
    final d = engine.diagnostics();
    expect(d.events.length, 50, reason: '诊断快照只返回最近 50 条事件');
    expect(d.events.first.to, 200 % 9);
    expect(d.events.last.to, 249 % 9);
    expect(d.cursor, 249 % 9);
  });

  // MARK: - 静音冻结阈值

  test('testSilenceFreezeSecondsDefaultAndSilentDiagnostics — 默认阈值 1.2 秒；静音时 silent == true', () {
    expect(FollowEngine.silenceFreezeSeconds, 1.2);

    final engine = FollowEngine(script);
    final d = engine.diagnostics(now: DateTime.fromMillisecondsSinceEpoch(0));
    expect(d.silent, isTrue, reason: '静音（无语音输入）时 diagnostics.silent 必须为 true');

    // 默认构造后控制接口仍正常工作
    engine.setCursor(2);
    expect(engine.cursor, 2);
    expect(engine.diagnostics().cursor, 2);
  });
}
