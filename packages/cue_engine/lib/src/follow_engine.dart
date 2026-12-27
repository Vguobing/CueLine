import 'dart:math' as math;

import 'script_index.dart';

/// 跟读状态（移植自 `CueCore/FollowEngine.swift`）
enum FollowState {
  following('跟随中'),
  waiting('等待中'),
  finished('已读完');

  const FollowState(this.label);
  final String label;
}

/// 引擎事件类型（诊断面板用）
enum EngineEventKind {
  advance('推进'),
  manual('手动接管'),
  reset('重置');

  const EngineEventKind(this.label);
  final String label;
}

/// 引擎事件
class EngineEvent {
  final String id;
  final DateTime time;
  final EngineEventKind kind;
  final int from;
  final int to;
  final String detail;

  EngineEvent({
    String? id,
    DateTime? time,
    required this.kind,
    required this.from,
    required this.to,
    required this.detail,
  })  : id = id ?? generateUuidV4(),
        time = time ?? DateTime.now();

  @override
  String toString() => 'EngineEvent(${kind.name} $from→$to $detail)';
}

/// 诊断快照（PRD F-11 实时诊断面板）
class DiagnosticsSnapshot {
  final FollowState state;
  final int cursor;
  final int scriptTokenCount;
  final double lastAvgScore;
  final double lastMatchedRatio;
  final String lastDeltaRaw;
  final double lagMs;
  final bool silent;
  final List<EngineEvent> events;

  const DiagnosticsSnapshot({
    required this.state,
    required this.cursor,
    required this.scriptTokenCount,
    required this.lastAvgScore,
    required this.lastMatchedRatio,
    required this.lastDeltaRaw,
    required this.lagMs,
    required this.silent,
    required this.events,
  });
}

/// 跟读引擎：单一游标驱动。自动跟读、手动拖动、匀速滚动共用同一个 `cursor`。
/// 只保留控制与诊断接口：init / cursor / state / setCursor / takeover / reset / diagnostics。
class FollowEngine {
  /// 静音冻结兜底（只显示状态，永不推进）
  static const double silenceFreezeSeconds = 1.2;

  final ScriptIndex script;

  int _cursor = 0;
  FollowState _state = FollowState.waiting;

  DateTime? _lastSpeechAt;
  DateTime? _lastAdvanceAt;
  final double _lastAvgScore = 0;
  final double _lastMatchedRatio = 0;
  final String _lastDeltaRaw = '';
  final List<EngineEvent> _events = [];

  FollowEngine(String script) : script = ScriptIndex(script);

  /// 阅读游标：下一个未读 token 索引
  int get cursor => _cursor;
  FollowState get state => _state;

  /// 直接跳转游标（拖动松手 / 回到开头 / 跳到末尾）。
  /// `currentCumulative` 为旧 consume 路径保留的参数，现不参与计算。
  void takeover({required int cursor, String currentCumulative = ''}) {
    final old = _cursor;
    final clamped = math.max(0, math.min(cursor, script.tokens.length));
    _cursor = clamped;
    _state = clamped >= script.tokens.length ? FollowState.finished : FollowState.following;
    _appendEvent(EngineEventKind.manual, old, clamped, '手动接管');
  }

  /// 直接设置游标（FollowMatcher 路径用：只推进光标）
  void setCursor(int newCursor) {
    final clamped = math.max(0, math.min(newCursor, script.tokens.length));
    final old = _cursor;
    _cursor = clamped;
    _state = clamped >= script.tokens.length ? FollowState.finished : FollowState.following;
    _lastAdvanceAt = DateTime.now();
    _appendEvent(EngineEventKind.advance, old, clamped, 'FollowMatcher 推进');
  }

  /// 重置到稿件开头
  void reset() {
    _cursor = 0;
    _state = FollowState.waiting;
    _appendEvent(EngineEventKind.reset, 0, 0, '重置');
  }

  /// 诊断快照
  DiagnosticsSnapshot diagnostics({DateTime? now}) {
    final at = now ?? DateTime.now();
    final bool silent;
    final last = _lastSpeechAt;
    if (last != null) {
      final elapsedSeconds = at.difference(last).inMicroseconds / 1e6;
      silent = elapsedSeconds >= silenceFreezeSeconds;
    } else {
      silent = true;
    }
    var lag = 0.0;
    final adv = _lastAdvanceAt;
    if (_state == FollowState.following && adv != null && last != null) {
      lag = adv.difference(last).inMicroseconds / 1e3;
    }
    final start = math.max(0, _events.length - 50);
    return DiagnosticsSnapshot(
      state: _state,
      cursor: _cursor,
      scriptTokenCount: script.tokens.length,
      lastAvgScore: _lastAvgScore,
      lastMatchedRatio: _lastMatchedRatio,
      lastDeltaRaw: _lastDeltaRaw,
      lagMs: lag,
      silent: silent,
      events: _events.sublist(start),
    );
  }

  void _appendEvent(EngineEventKind kind, int from, int to, String detail) {
    _events.add(EngineEvent(kind: kind, from: from, to: to, detail: detail));
    if (_events.length > 200) {
      _events.removeRange(0, _events.length - 200);
    }
  }
}

/// RFC 4122 v4 UUID（大写，与 Swift `UUID().uuidString` 同形）
String generateUuidV4() {
  final rnd = math.Random.secure();
  final b = List<int>.generate(16, (_) => rnd.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final hex = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join().toUpperCase();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-'
      '${hex.substring(16, 20)}-${hex.substring(20)}';
}
