import 'dart:async';
import 'dart:math' as math;

import 'package:cue_engine/cue_engine.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/scheduler.dart';

import '../app/settings_store.dart';
import '../models/script_item.dart';
import 'line_breaker.dart';
import 'speech_driver.dart';

/// 提词画布一次渲染所需的全部状态（VM 按「签名变化」推送，不是每帧推）
class PrompterRenderState {
  final List<String> lineTexts;
  final double fontSize;
  final double lineHeight;

  /// 阅读行（米金高亮条压在它上面；变体 2 = 黑字）
  final int cursorLine;
  final bool showBar;

  /// 行号 < readBoundary 视为已读（灰色）
  final int readBoundary;

  /// 文字左右内边距（pt）——「边距」
  final double textInsetX;
  final PrompterTextAlign textAlign;

  /// 内容顶部留白（pt）：第一行也停在锚点位置，不贴框顶
  final double contentTopPad;

  /// 内容底部留白（pt）：最后一行也能停在锚点位置
  final double contentBottomPad;

  const PrompterRenderState({
    required this.lineTexts,
    required this.fontSize,
    required this.lineHeight,
    required this.cursorLine,
    required this.showBar,
    required this.readBoundary,
    required this.textInsetX,
    required this.textAlign,
    required this.contentTopPad,
    required this.contentBottomPad,
  });

  /// 内容总高（= 可滚动范围 + 可见高）
  double get contentHeight =>
      contentTopPad + lineTexts.length * lineHeight + contentBottomPad;
}

/// 提词编排器：引擎（游标）+ 语音驱动（输入）+ 滚动弹簧（输出）三合一。
/// 移植自 iOS `CueLine/Prompter/PrompterViewModel.swift`（M3 不含相机与语音插件：
/// 录制/相机由页面层的 `RecordingFacade` 占位，语音由 `SpeechDriver` 接口注入，M4 接原生插件）。
///
/// 单一游标驱动：语音跟读 / 匀速自动滚动 / 手动滚动共用同一个 offset。
class PrompterViewModel extends ChangeNotifier {
  PrompterViewModel({
    required this.script,
    required SettingsStore settings,
    this.speechFactory,
  }) : _settings = settings {
    _scriptIndex = ScriptIndex(script.content);
    _engine = FollowEngine(script.content);
    _scriptKeys = _scriptIndex.tokenKeys;

    // 从设置存储载入初值（与设置页 / 面板同源）
    fontSize = settings.fontSize;
    lineHeightRatio = settings.lineHeightRatio;
    textMargin = settings.textMargin;
    textAlign = PrompterTextAlign.fromRaw(settings.textAlign);
    autoLineBreak = settings.autoLineBreak;
    autoSpeed = settings.autoSpeed;
    readLineFraction = _clampReadLine(settings.readLineFraction);
    featherFraction = _clampFeather(settings.featherFraction);
    _physics.omega = math.min(36, math.max(6, 2.6 / featherFraction));
    panelOpacity = settings.panelOpacity;
    panelHeightLevel = settings.panelHeightLevel;
    panelTopOffset = settings.panelTopOffset;
    mirrorH = settings.mirrorH;
    mirrorV = settings.mirrorV;
    settings.addListener(_onSettingsChanged);
  }

  final ScriptItem script;
  final SettingsStore _settings;
  final SpeechDriverFactory? speechFactory;

  /// 是否接了语音插件驱动（M3 = false；M4 注入原生插件后为 true）
  bool get hasSpeechDriver => speechFactory != null;

  late ScriptIndex _scriptIndex;
  late FollowEngine _engine;
  SpeechDriver? _driver;
  String _lastCumulative = '';
  bool _userWantsVoice = false;
  bool _isStartingVoice = false;
  bool _disposed = false;

  /// 连续启动失败达到上限就停止自动重试（对应 iOS `maxSFStartFailures`）
  static const int maxStartFailures = 4;
  int _startFailureCount = 0;

  /// 语音会话代号：每次启动 / 停止递增，迟到的旧驱动回调按代号丢弃
  int _voiceGeneration = 0;
  Timer? _reconnectTimer;

  /// 本次识别会话是否真的产出过文字：没产出文字就出错（含「就绪后立刻出错」）计为启动失败
  bool _sessionProducedText = false;

  /// 滚动偏移镜像（诊断 / 测试探针用；画布通过回调读）
  double scrollOffset = 0;

  /// 临界阻尼弹簧（跟读 / 跳转吸附共用）
  final FollowSpring _physics = FollowSpring(omega: 20);

  /// 跳转 / 松手吸附时的目标（null = 跟读连续目标）
  double? _snapTarget;

  /// 帧驱动：Ticker（60/120Hz 垂直同步；空闲时自动停）
  Ticker? _ticker;

  /// 稿子 token 级键序列（FollowMatcher 稿件侧输入，init/reload 时取自 ScriptIndex.tokenKeys）
  List<String> _scriptKeys = const [];

  /// 手动跳转后的保持期：期间跟读不推进
  DateTime? _holdUntil;

  /// 手动跳转（回到开头 / 跳到末尾 / 重置）后的保持期秒数：与 FollowEngine 手动接管口径一致
  static const double jumpHoldInterval = 8;

  int _layoutRevision = 0;
  _CanvasSignature _lastCanvasSignature = const _CanvasSignature();

  // MARK: UI 状态
  bool isRunning = false;

  /// 播放键状态：匀速自动滚动中（独立于语音跟读 isRunning）
  bool isAutoScrolling = false;
  FollowState state = FollowState.waiting;
  String statusMessage = '';
  bool isEngineActive = false; // 语音后端是否已启动
  bool isVoicePreparing = false; // 语音链路准备中
  double micLevel = 0; // 麦克风音量（0~1）
  bool permissionDenied = false;
  String toast = '';
  Timer? _toastTimer;

  void showToast(String text) {
    toast = text;
    _toastTimer?.cancel();
    _toastTimer = Timer(const Duration(milliseconds: 1600), () {
      if (_disposed) return;
      toast = '';
      _notify();
    });
    _notify();
  }

  /// 游标当前所在行
  int get lineOfCursor => _cursorLineIndex();

  // MARK: 布局参数（显示设置面板 / 设置页可调，key 与 SettingsStore 同名）
  double fontSize = 33;
  double lineHeightRatio = 1.15;
  double textMargin = 0.10;
  PrompterTextAlign textAlign = PrompterTextAlign.left;
  double readLineFraction = 0.56;
  double featherFraction = 0.13;
  double autoSpeed = 78;
  bool mirrorH = false;
  bool mirrorV = false;
  bool autoLineBreak = true;

  // MARK: 布局缓存
  LineBreakResult? breakResult;
  Size viewportSize = Size.zero;
  double safeAreaTop = 44;

  /// 状态行高度：至少 28pt
  double get statusAreaHeight => math.max(safeAreaTop, 28);

  // MARK: 浮窗
  Size panelSize = const Size(414, 308);

  /// 用户拖把手造成的下移量 0...180pt（位置记忆）
  double panelTopOffset = 0;

  /// 浮窗最小顶部位置：状态行下方 6pt
  double get panelTopMin => statusAreaHeight + 6;

  /// 浮窗顶部位置（上）
  double get panelTopPadding => panelTopMin + panelTopOffset;
  double panelLeadingPadding = 8;
  Offset? panelDragBase;

  /// 展开面板（工具条上方设置行）占用高度
  double expandedPanelReserve = 0;

  /// 浮窗浓度（默认 35%）
  double panelOpacity = 0.35;

  /// 提词器高度档位：0 小 / 1 中 / 2 大（默认中）
  int panelHeightLevel = 1;

  // MARK: 全屏提词台模式（不改写用户保存的显示设置）
  bool isStageMode = false;
  double get stageTopInset => statusAreaHeight + 44;
  double get stageBottomInset => 150;

  DiagnosticsSnapshot? diagnostics;

  /// 画布渲染状态（ValueNotifier：画布独立监听，不触发整页重建）
  final ValueNotifier<PrompterRenderState?> renderState =
      ValueNotifier<PrompterRenderState?>(null);

  /// VM → 画布：把滚动偏移写入当前画布（由画布组件注入）
  void Function(double offset)? _presentOffsetHook;

  /// 用户手指是否正在控制滚动（拖动 / 惯性滑行中）
  bool _userInteracting = false;
  bool get isUserInteracting => _userInteracting;

  void _notify() {
    if (_disposed) return;
    notifyListeners();
  }

  // MARK: - 排版（提词台模式用独立的大字参数，不改写用户保存的设置）

  /// 提词台模式字号：按屏宽放大（430pt 宽 ≈ 47pt），夹在 40…68
  double get stageFontSize => math.max(40, math.min(68, viewportSize.width * 0.11));
  double get effectiveFontSize => isStageMode ? stageFontSize : fontSize;
  double get effectiveLineHeightRatio => isStageMode ? 1.2 : lineHeightRatio;

  /// 行高（pt）= 字号 × 行高倍数
  double get lineHeight => effectiveFontSize * effectiveLineHeightRatio;
  double get effectiveTextMargin => isStageMode ? 0.08 : textMargin;

  /// 文字左右内边距（pt）：宽度 × 左右合计边距 / 2（最小 2pt）
  double get textInsetX {
    final width = isStageMode ? viewportSize.width : panelSize.width;
    return math.max(2, width * effectiveTextMargin / 2);
  }

  /// 画布绘制/测量共用的字体样式（系统字体 · 半粗）
  TextStyle get textStyle =>
      TextStyle(fontSize: effectiveFontSize, fontWeight: FontWeight.w600);

  // MARK: - 布局

  /// 重新计算浮窗/画布几何（全屏坐标系：size 为整屏尺寸，safeTop 为顶部安全区高度）
  void updateLayout(Size size, double safeTop) {
    viewportSize = size;
    safeAreaTop = safeTop;
    panelSize = Size(
      math.min(math.max(1, size.width - 16), 560),
      _panelHeightFor(panelHeightLevel),
    );
    panelLeadingPadding = math.max(0, (size.width - panelSize.width) / 2);
    _clampPanelTopOffset();
    _rebuildBreakResult();
    _pinOffsetToTarget();
    _notify();
  }

  /// 浮窗高度档位 → 实际高度（大/中/小）
  double _panelHeightFor(int level) {
    final double ratio;
    switch (level) {
      case 0:
        ratio = 0.21;
      case 1:
        ratio = 0.27;
      default:
        ratio = 0.33;
    }
    final h = viewportSize.height > 0 ? viewportSize.height : 932.0;
    return math.max(160, math.min(h * ratio, 460));
  }

  /// 浮窗最多能往下拖多少（0...180pt，且保证底部主控胶囊 / 展开菜单不压到浮窗）
  double _maxPanelTopOffset() {
    final bottomReserve = 230.0 + expandedPanelReserve;
    final available = viewportSize.height - bottomReserve - panelSize.height - panelTopMin;
    return math.max(0, math.min(180, available));
  }

  void _clampPanelTopOffset() {
    panelTopOffset = math.max(0, math.min(_maxPanelTopOffset(), panelTopOffset));
  }

  /// 展开的面板多了几行设置：通知 VM 腾出底部空间
  void setExpandedPanelReserve(double height) {
    final clamped = math.max(0.0, height);
    if ((clamped - expandedPanelReserve).abs() <= 0.5) return;
    expandedPanelReserve = clamped;
    _clampPanelTopOffset();
  }

  /// 字号即时调整（步进 1，范围 18...44）
  void setFontSize(double size) {
    final clamped = math.max(18.0, math.min(44.0, size.roundToDouble()));
    if (clamped == fontSize) return;
    fontSize = clamped;
    _settings.setFontSize(clamped);
    _typographyChanged();
    _notify();
  }

  /// 行高倍数调整（默认 1.15，步进 0.05，范围 1.0...2.0）
  void setLineHeightRatio(double ratio) {
    final clamped = math.max(1.0, math.min(2.0, (ratio * 20).round() / 20));
    if ((clamped - lineHeightRatio).abs() <= 0.001) return;
    lineHeightRatio = clamped;
    _settings.setLineHeightRatio(clamped);
    _typographyChanged();
    _notify();
  }

  /// 边距调整（左右合计占比，默认 10%，步进 1%，范围 0...30%）
  void setTextMargin(double margin) {
    final clamped = math.max(0.0, math.min(0.30, (margin * 100).round() / 100));
    if ((clamped - textMargin).abs() <= 0.0005) return;
    textMargin = clamped;
    _settings.setTextMargin(clamped);
    _typographyChanged();
    _notify();
  }

  /// 对齐方式（左/中/右）：不改断行，但刷新画布渲染签名并重新吸附锚点
  void setTextAlign(PrompterTextAlign align) {
    if (align == textAlign) return;
    textAlign = align;
    _settings.setTextAlign(align.raw);
    _layoutRevision += 1;
    _pinOffsetToTarget();
    _notify();
  }

  /// 字号 / 行高 / 边距变化后：重排断行 → 立即生效 → 锚点自洽
  void _typographyChanged() {
    _rebuildBreakResult();
    _pinOffsetToTarget();
  }

  /// 智能自动断行开关
  void setAutoLineBreak(bool on) {
    if (autoLineBreak == on) return;
    autoLineBreak = on;
    _settings.setAutoLineBreak(on);
    _typographyChanged();
    _notify();
  }

  /// 外部（设置页）改动滚动速度
  void setAutoSpeed(double speed) {
    final clamped = math.max(6.0, math.min(180.0, speed));
    if ((clamped - autoSpeed).abs() <= 0.001) return;
    autoSpeed = clamped;
    _notify();
  }

  static double _clampFeather(double value) => math.max(0.06, math.min(0.5, value));
  static double _clampReadLine(double value) =>
      math.max(0.35, math.min(0.70, (value * 100).round() / 100));

  /// 滚动柔缓度（滑杆 0.06…0.5，默认 0.13）→ 临界阻尼弹簧自然频率 omega。
  /// 映射 omega = clamp(2.6 / feather, 6, 36)：feather = 0.13 → omega = 20。
  void setFeatherFraction(double value) {
    final clamped = _clampFeather(value);
    if ((clamped - featherFraction).abs() > 0.001) {
      featherFraction = clamped;
      _settings.setFeatherFraction(clamped);
    }
    _physics.omega = math.min(36, math.max(6, 2.6 / featherFraction));
  }

  /// 外部（设置页）改动锚点位置（滑杆 35%…70%，默认 0.56）：当前朗读行固定在画布高度的比例
  void setReadLineFraction(double value) {
    final clamped = _clampReadLine(value);
    if ((clamped - readLineFraction).abs() <= 0.0005) return;
    readLineFraction = clamped;
    _settings.setReadLineFraction(clamped);
    _pinOffsetToTarget();
    _notify();
  }

  /// 滚动速度档位（QCam − 13 ＋：1...30 档，默认 13；每档 6 pt/s → 默认 78 pt/s）
  int get speedLevel => math.max(1, math.min(30, (autoSpeed / 6).round()));

  void adjustSpeedLevel(int delta) {
    final newLevel = math.max(1, math.min(30, speedLevel + delta));
    if (newLevel == speedLevel) return;
    autoSpeed = newLevel * 6.0;
    _settings.setAutoSpeed(autoSpeed);
    _notify();
  }

  /// 是否有稿可滚（稿件超过一屏）
  bool get canScroll => maxOffset() > 0.5;

  /// 浮窗不透明度（默认 35%，步进 5%，范围 30%...100%）
  void setPanelOpacity(double value) {
    final clamped = math.max(0.30, math.min(1.0, (value * 20).round() / 20));
    if ((clamped - panelOpacity).abs() <= 0.001) return;
    panelOpacity = clamped;
    _settings.setPanelOpacity(clamped);
    _notify();
  }

  /// 提词器高度档位（大/中/小）
  void setPanelHeightLevel(int level) {
    final clamped = math.max(0, math.min(2, level));
    if (clamped == panelHeightLevel) return;
    panelHeightLevel = clamped;
    _settings.setPanelHeightLevel(clamped);
    if (viewportSize == Size.zero) {
      _notify();
      return;
    }
    panelSize = Size(panelSize.width, _panelHeightFor(clamped));
    _clampPanelTopOffset();
    _typographyChanged();
    _notify();
  }

  /// 拖把手移动浮窗（只上下移动；往下最多约 180pt，往上到顶不可再上）
  void movePanel(Offset translation) {
    panelDragBase ??= Offset(panelLeadingPadding, panelTopOffset);
    final base = panelDragBase!;
    panelTopOffset = math.max(0, math.min(_maxPanelTopOffset(), base.dy + translation.dy));
    _notify();
  }

  /// 拖动结束：记住浮窗位置
  void endPanelDrag() {
    panelDragBase = null;
    _settings.setPanelTopOffset(panelTopOffset);
  }

  /// 进入 / 退出全屏提词台：同一套滚动引擎，只换大字号全屏排版（不改写用户设置）
  void setStageMode(bool on) {
    if (isStageMode == on) return;
    isStageMode = on;
    _rebuildBreakResult();
    _pinOffsetToTarget();
    _notify();
  }

  void applyFontSize() {
    if (viewportSize == Size.zero) return;
    _rebuildBreakResult();
    _pinOffsetToTarget();
  }

  void _rebuildBreakResult() {
    final width = isStageMode ? viewportSize.width : panelSize.width;
    final usable = math.max(1.0, width - textInsetX * 2);
    breakResult = LineBreaker.breakLines(
      script: _scriptIndex,
      style: textStyle,
      maxWidth: usable,
      smartBreak: autoLineBreak,
    );
    _layoutRevision += 1;
  }

  /// 画布可见高度（面板高 − 把手 16 − 底部薄边 8；提词台模式 = 整屏高减上下留白）
  double get canvasHeight => isStageMode
      ? math.max(1, viewportSize.height - stageTopInset - stageBottomInset)
      : panelSize.height - 16 - 8;

  /// 内容顶部留白（pt）：让第一行也停在锚点位置而不是贴着框顶
  double get contentTopPad => readLineOffset();

  /// 内容底部留白（pt）：让最后一行也能停在锚点位置
  double get contentBottomPad => math.max(0, canvasHeight - readLineOffset() - lineHeight);

  /// 滚动坐标系里的锚点（内容整体下移 contentTopPad 后，锚点在滚动坐标中上移到 0）
  double get scrollAnchorY => readLineOffset() - contentTopPad;

  double maxOffset() {
    final br = breakResult;
    if (br == null || br.lines.isEmpty) return 0;
    final contentHeight =
        contentTopPad + br.lines.length * lineHeight + contentBottomPad;
    return math.max(0, contentHeight - canvasHeight);
  }

  /// 当前阅读行在画布内的锚点位置（画布高 × 锚点比例）
  double readLineOffset() => canvasHeight * readLineFraction;

  /// 当前阅读行（离散目标 / 高亮条 / 已读分界共用）。
  /// 游标语义是「下一个未读 token」：游标落在哪一行，阅读行就是哪一行。
  int _cursorLineIndex() {
    final br = breakResult;
    if (br == null || br.lines.isEmpty || _scriptIndex.tokens.isEmpty || _engine.cursor <= 0) {
      return 0;
    }
    final tokenIdx = math.max(0, math.min(_engine.cursor, _scriptIndex.tokens.length - 1));
    return br.lineOfToken[tokenIdx];
  }

  /// 游标 → 滚动目标（离散）：让当前阅读行顶部停在锚点
  double targetOffset() {
    final br = breakResult;
    if (br == null || br.lines.isEmpty) return 0;
    return ScrollTarget.anchorOffset(
      line: _cursorLineIndex(),
      lineHeight: lineHeight,
      anchorY: scrollAnchorY,
      maxOffset: maxOffset(),
    );
  }

  /// 游标 → 滚动目标（连续）：行号 + 行内进度 → 偏移（行内每前进一个字，目标连续前移一点）
  double continuousTargetOffset() {
    final br = breakResult;
    if (br == null || br.lines.isEmpty || _scriptIndex.tokens.isEmpty) return 0;
    final cursor = _engine.cursor;
    if (cursor <= 0) return 0;
    final t = math.min(cursor - 1, _scriptIndex.tokens.length - 1);
    final line = br.lineOfToken[t];
    final first = br.lines[line].first;
    final last = br.lines[line].last;
    final span = math.max(1, last - first + 1);
    final progress = (t - first + 1) / span;
    return ScrollTarget.continuousOffset(
      line: line,
      progress: progress,
      lineHeight: lineHeight,
      anchorY: scrollAnchorY,
      maxOffset: maxOffset(),
    );
  }

  // MARK: - 每帧驱动（Ticker，60/120Hz）

  /// 启动帧驱动（ProMotion 上跑 120Hz）。每帧只做：同步渲染签名（变了才推）→ 物理迭代 → 写画布 offset。
  void startTicking() {
    _ticker ??= Ticker(_onFrame);
    if (!_ticker!.isActive) {
      _lastTickDate = null;
      _ticker!.start();
    }
  }

  void _onFrame(Duration _) {
    tick();
  }

  void stopTicking() {
    _ticker?.stop();
  }

  /// 需要帧驱动时确保启动（跳转吸附 / 松手吸附 / 自动滚动 / 语音跟读）
  void _ensureTicking() {
    if (_ticker == null || !_ticker!.isActive) startTicking();
  }

  DateTime? _lastTickDate;
  DateTime _lastVerifyLog = DateTime.fromMillisecondsSinceEpoch(0);

  void tick({DateTime? now}) {
    if (breakResult == null || viewportSize == Size.zero) return;
    final t = now ?? DateTime.now();
    _syncCanvasRenderState();

    final interacting = _userInteracting;
    if (!interacting) {
      final maxOff = maxOffset();
      final dt = _frameDelta(t);
      if (isAutoScrolling) {
        // 播放键：按滚动速度匀速自动下滚
        if (maxOff <= 0.5) {
          _stopAutoScroll();
        } else {
          final next = ScrollTarget.clamp(_physics.offset + autoSpeed * dt, maxOffset: maxOff);
          _physics.reset(offset: next);
          _presentOffset(next);
          _syncCursorFromOffset();
          if (next >= maxOff - 0.01) {
            _stopAutoScroll(); // 滚到底：自动暂停
          }
        }
      } else if (isRunning || _snapTarget != null) {
        // 语音跟读 / 跳转吸附：临界阻尼弹簧追连续目标
        final target = _snapTarget ?? continuousTargetOffset();
        _physics.step(to: target, dt: dt, maxOffset: maxOff);
        _presentOffset(_physics.offset);
        if (_snapTarget != null && _physics.isSettled(at: target)) {
          _snapTarget = null;
        }
      }
    }

    // 诊断快照与状态 1Hz 更新
    if (t.difference(_lastVerifyLog).inMilliseconds >= 1000) {
      _lastVerifyLog = t;
      _syncStateForUI();
    }

    // 空闲时停表：未跟读 / 无吸附 / 未自动滚动 → 不再空转耗电
    if (!isRunning && _snapTarget == null && !isAutoScrolling) {
      stopTicking();
    }
  }

  double _frameDelta(DateTime now) {
    final last = _lastTickDate;
    _lastTickDate = now;
    if (last == null) return 1.0 / 120.0;
    final dt = now.difference(last).inMicroseconds / 1e6;
    // 上限与 FollowSpring.step 的 dt 钳制（0.1s）同口径：卡顿帧不会慢放动画
    if (dt <= 0 || dt > 0.1) return 1.0 / 120.0;
    return dt;
  }

  /// 物理落位：写镜像 offset + 画布
  void _presentOffset(double offset) {
    if (scrollOffset != offset) scrollOffset = offset;
    _presentOffsetHook?.call(offset);
  }

  /// 布局 / 字号变化后：直接落到当前目标（不做动画）
  void _pinOffsetToTarget() {
    final tgt = continuousTargetOffset();
    _snapTarget = null;
    _physics.reset(offset: tgt);
    _presentOffset(tgt);
    _syncCanvasRenderState(force: true);
    _lastTickDate = null;
  }

  void _syncCursorFromOffset() {
    final br = breakResult;
    if (br == null || br.lines.isEmpty) return;
    final line = ScrollTarget.anchorLine(
      offset: _physics.offset,
      anchorY: scrollAnchorY,
      lineHeight: lineHeight,
      lineCount: br.lines.length,
    );
    final firstToken = br.lines[line].first;
    if (firstToken > _engine.cursor) {
      _engine.takeover(cursor: firstToken, currentCumulative: _lastCumulative);
    }
  }

  void _syncStateForUI() {
    final d = _engine.diagnostics(now: DateTime.now());
    diagnostics = d;
    if (state != d.state) {
      state = d.state;
      _notify();
    }
  }

  // MARK: - 语音跟读控制（M4：原生语音插件经 SpeechDriver 注入；无驱动时给出提示）

  void startVoice() {
    if (isEngineActive || _isStartingVoice) return;
    final factory = speechFactory;
    if (factory == null) {
      // 无原生语音插件（M3 测试 / 不支持的平台）
      statusMessage = '语音识别将在 M4 接入（原生插件）';
      _notify();
      return;
    }
    _userWantsVoice = true;
    _isStartingVoice = true;
    _startFailureCount = 0; // 用户手动开启：连续启动失败计数重新计
    permissionDenied = false;
    statusMessage = '';
    _startBackend();
  }

  void _startBackend() {
    final factory = speechFactory;
    if (factory == null) return;
    final gen = ++_voiceGeneration;
    isVoicePreparing = true;
    isEngineActive = false;
    isRunning = false;
    statusMessage = '正在准备语音识别…';
    _notify();
    final driver = factory(contextualStrings: _biasVocabulary());
    _driver = driver;
    _sessionProducedText = false;
    final started = driver.start(
      onCumulative: (text) {
        if (gen == _voiceGeneration) handleCumulative(text);
      },
      onLevel: (peak) {
        if (gen != _voiceGeneration) return;
        // 增益 ×4 + 平滑：正常说话时音量条明显跳动
        micLevel = math.max(math.min(1.0, peak * 4), micLevel * 0.9);
        _notify();
      },
      onReady: () {
        if (gen == _voiceGeneration) _handleReady();
      },
      onError: (msg) {
        if (gen == _voiceGeneration) _handleError(msg);
      },
      onFinal: () {
        if (gen == _voiceGeneration) _handleFinalRestart();
      },
    );
    _isStartingVoice = false;
    if (!started) {
      _handleError('语音识别无法启动（请检查麦克风权限与系统语言支持）');
    }
    // started == true：启动流程已受理，就绪与否由 onReady / onError 落定（原生插件异步就绪）
  }

  /// 后端就绪（onReady）：准备态 → 跟读运行态。
  /// 注意：连续启动失败计数不在这里清零——Android 系统识别器会先回调「就绪」再立刻报
  /// 语言包缺失等错误，若就绪即清零会无限重连；只有真正产出文字（handleCumulative）才清零。
  void _handleReady() {
    if (_disposed || !_userWantsVoice) return;
    _isStartingVoice = false;
    permissionDenied = false;
    isVoicePreparing = false;
    isEngineActive = true;
    isRunning = true;
    statusMessage = '';
    _ensureTicking();
    showToast('语音跟踪已开启');
  }

  void stopVoice() {
    _userWantsVoice = false;
    _isStartingVoice = false;
    _voiceGeneration++; // 作废仍在等待的异步启动 / 旧驱动的迟到回调
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _startFailureCount = 0;
    _sessionProducedText = false;
    _driver?.stop();
    _driver = null;
    isVoicePreparing = false;
    isEngineActive = false;
    isRunning = false;
    state = FollowState.waiting;
    micLevel = 0;
    statusMessage = '';
    _physics.stop();
    _lastTickDate = null;
    _notify();
  }

  /// 识别出错：自动重连（只重置识别会话侧状态；游标与画布位置保留）
  void _handleError(String msg) {
    if (!_userWantsVoice) return;
    if (msg == 'permission-denied') {
      // 权限被拒：停手，等用户去系统设置开启后手动重开
      permissionDenied = true;
      _userWantsVoice = false;
      _voiceGeneration++;
      _driver?.stop();
      _driver = null;
      isVoicePreparing = false;
      isEngineActive = false;
      isRunning = false;
      statusMessage = '麦克风或语音识别权限被拒绝';
      _notify();
      return;
    }
    statusMessage = msg.contains('1110')
        ? '识别引擎短暂未收到声音，正在自动恢复…'
        : '语音识别中断，正在自动恢复…';
    _voiceGeneration++;
    _driver?.stop();
    _driver = null;
    isEngineActive = false;
    isRunning = false;
    _lastCumulative = '';
    _physics.stop();
    if (!_sessionProducedText) {
      // 本会话还没产出任何文字就失败（未就绪失败 / 就绪后立刻出错）：计为一次启动失败；
      // 连续达到上限就停止自动重试（否则 handleError 每 1.5 秒重连会无限循环；
      // 用户手动再点语音开关仍可重试）
      _startFailureCount += 1;
      if (_startFailureCount >= maxStartFailures) {
        _startFailureCount = 0;
        _userWantsVoice = false;
        isVoicePreparing = false;
        statusMessage = '语音识别无法启动：请检查麦克风权限与系统语音识别是否可用';
        _notify();
        return;
      }
    }
    _notify();
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(const Duration(milliseconds: 1500), () {
      if (_disposed) return;
      if (!_userWantsVoice || isEngineActive) return;
      _startBackend();
    });
  }

  /// 识别自然结束（时长上限 / 长静音）：重建识别会话（只重置识别侧状态）
  void _handleFinalRestart() {
    if (!_userWantsVoice) return;
    _voiceGeneration++;
    _driver?.stop();
    _driver = null;
    isEngineActive = false;
    isRunning = false;
    _lastCumulative = '';
    _physics.stop();
    _notify();
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(const Duration(milliseconds: 300), () {
      if (_disposed) return;
      if (!_userWantsVoice || isEngineActive) return;
      _startBackend();
    });
  }

  /// 稿件词表（对应 iOS `biasVocabulary`）：出现 ≤2 次的词按显示长度降序取前 60 个，
  /// 传给识别后端做 contextualStrings，提升专有名词识别率。
  List<String> _biasVocabulary() {
    final freq = <String, int>{};
    final display = <String, String>{};
    for (final t in _scriptIndex.tokens) {
      freq[t.key] = (freq[t.key] ?? 0) + 1;
      display.putIfAbsent(t.key, () => t.raw);
    }
    final rare = freq.entries.where((e) => e.value <= 2).map((e) => e.key).toList();
    rare.sort((a, b) => (display[b] ?? '').length.compareTo((display[a] ?? '').length));
    return rare.take(60).map((k) => display[k] ?? k).toList();
  }

  /// 识别累积串 → 引擎窄窗口增量对齐（FollowMatcher：token 下标域）
  void handleCumulative(String text, {DateTime? now}) {
    _lastCumulative = text;
    if (text.isNotEmpty) {
      _sessionProducedText = true;
      _startFailureCount = 0;
    }
    // 手动跳转保持期内：跟读不推进，等用户读到跳转位置附近
    final hold = _holdUntil;
    if (hold != null && (now ?? DateTime.now()).isBefore(hold)) {
      return;
    }
    final heard = FollowMatcher.keys(text);
    final newCursor = FollowMatcher.follow(
      cursor: _engine.cursor,
      script: _scriptKeys,
      heard: heard,
    );
    if (newCursor != _engine.cursor) {
      _engine.setCursor(newCursor);
      _syncCanvasRenderState();
    }
  }

  // MARK: - 画布接入 / 手动滚动

  /// 画布组件创建时注入：VM 通过 [scrollTo] 把物理位移写进画布的滚动偏移
  void attachCanvas({required void Function(double offset) scrollTo}) {
    _presentOffsetHook = scrollTo;
    _syncCanvasRenderState(force: true);
    scrollTo(_physics.offset);
  }

  /// 画布组件销毁时断开（只清掉自己挂上去的钩子，避免旧画布误清掉新画布）
  void detachCanvas(void Function(double offset) scrollTo) {
    if (_presentOffsetHook == scrollTo) _presentOffsetHook = null;
  }

  double _scrollBeganOffset = 0;

  /// 手指开始拖动画布：弹簧让位，取消未完成的吸附
  void userScrollBegan() {
    _snapTarget = null;
    _scrollBeganOffset = scrollOffset;
    _userInteracting = true;
    _lastTickDate = null;
  }

  /// 画布偏移变化（用户拖动 / 惯性滑行 / 物理落位都会走到）
  void canvasOffsetChanged(double offset) {
    if (scrollOffset != offset) scrollOffset = offset;
  }

  /// 手动滚动停稳（松手无惯性，或惯性滑行结束）：
  /// 游标接管到锚点所在行，再平滑吸附到该行锚点。
  void userScrollSettled(double offset) {
    _userInteracting = false;
    final maxOff = maxOffset();
    if (!(maxOff > 0.5) || offset < -0.5 || offset > maxOff + 0.5) {
      _snapTarget = null;
      _physics.reset(offset: ScrollTarget.clamp(offset, maxOffset: maxOff));
      return;
    }
    final settled = ScrollTarget.clamp(offset, maxOffset: maxOff);
    if ((settled - _scrollBeganOffset).abs() < 2) {
      _snapTarget = null;
      _physics.reset(offset: settled);
      return;
    }
    _physics.reset(offset: settled);
    _snapTarget = null;
    final br = breakResult;
    if (br == null || br.lines.isEmpty) return;
    final line = ScrollTarget.anchorLine(
      offset: settled,
      anchorY: scrollAnchorY,
      lineHeight: lineHeight,
      lineCount: br.lines.length,
    );
    final token = br.lines[line].first;
    _engine.takeover(cursor: token, currentCumulative: _lastCumulative);
    if (isRunning) state = FollowState.following;
    // 游标已落在第 line 行行首 → cursorLineIndex 就是 line → targetOffset = anchorOffset(line)
    _snapTarget = targetOffset();
    _ensureTicking();
    _lastTickDate = null;
    _syncCanvasRenderState();
    _notify();
  }

  // MARK: - 画布渲染状态

  void _syncCanvasRenderState({bool force = false}) {
    final cursorLine = _cursorLineIndex();
    // 跟读 / 自动滚动中隐藏米金高亮条；空闲时压在当前行
    final activelyFollowing = isRunning || isAutoScrolling;
    final showBar = !activelyFollowing || _engine.cursor == 0;
    // 已读分界 = 当前阅读行：行号 < readBoundary 的行整行置灰
    var readBoundary = 0;
    if (isRunning && _engine.cursor > 0) {
      readBoundary = _cursorLineIndex();
    }
    final sig = _CanvasSignature(
      layoutRev: _layoutRevision,
      cursorLine: cursorLine,
      showBar: showBar,
      readBoundary: readBoundary,
      running: isRunning,
    );
    if (!force && sig == _lastCanvasSignature) return;
    _lastCanvasSignature = sig;

    final br = breakResult;
    if (br == null || br.lines.isEmpty) {
      renderState.value = PrompterRenderState(
        lineTexts: const [],
        fontSize: effectiveFontSize,
        lineHeight: lineHeight,
        cursorLine: 0,
        showBar: false,
        readBoundary: 0,
        textInsetX: textInsetX,
        textAlign: textAlign,
        contentTopPad: contentTopPad,
        contentBottomPad: contentBottomPad,
      );
      return;
    }
    renderState.value = PrompterRenderState(
      lineTexts: br.lineTexts,
      fontSize: effectiveFontSize,
      lineHeight: lineHeight,
      cursorLine: cursorLine,
      showBar: showBar,
      readBoundary: readBoundary,
      textInsetX: textInsetX,
      textAlign: textAlign,
      contentTopPad: contentTopPad,
      contentBottomPad: contentBottomPad,
    );
  }

  /// 平滑滚到目标（临界阻尼弹簧由 tick 驱动）
  void _snap(double target) {
    final clamped = ScrollTarget.clamp(target, maxOffset: maxOffset());
    if (isAutoScrolling) {
      // 自动滚动中跳转：直接落位，随后从新位置继续匀速滚
      _physics.reset(offset: clamped);
      _presentOffset(clamped);
      _syncCursorFromOffset();
      return;
    }
    _snapTarget = clamped;
    _ensureTicking();
    _lastTickDate = null;
    _syncCanvasRenderState();
  }

  // MARK: - 播放键（匀速自动滚动，独立于语音跟读开关）

  void toggleAutoScroll() {
    if (isAutoScrolling) {
      _stopAutoScroll();
    } else {
      _startAutoScroll();
    }
  }

  void _startAutoScroll() {
    if (maxOffset() <= 0.5) {
      showToast('稿件不足一屏，无需滚动');
      return;
    }
    // 已在末尾：从头开始播放
    if (_physics.offset >= maxOffset() - 0.5) {
      _engine.takeover(cursor: 0, currentCumulative: _lastCumulative);
      _physics.reset(offset: 0);
      _presentOffset(0);
    }
    isAutoScrolling = true;
    _snapTarget = null;
    _ensureTicking();
    _lastTickDate = null;
    _physics.reset(offset: _physics.offset);
    _syncCanvasRenderState();
    _notify();
  }

  void _stopAutoScroll() {
    if (!isAutoScrolling) return;
    isAutoScrolling = false;
    _physics.stop();
    _lastTickDate = null;
    _syncCanvasRenderState();
    _notify();
  }

  /// 一键置顶：游标与滚动归零，保持跟读常驻
  void jumpToTop() {
    _engine.takeover(cursor: 0, currentCumulative: _lastCumulative);
    _snap(0);
    _holdUntil = DateTime.now().add(const Duration(seconds: 8));
    showToast('已回到开头');
  }

  /// 一键到尾：游标与滚动置到末尾，保持跟读常驻
  void jumpToEnd() {
    final br = breakResult;
    if (br == null || br.lines.isEmpty) return;
    final lastToken = math.max(0, _scriptIndex.tokens.length - 1);
    _engine.takeover(cursor: lastToken, currentCumulative: _lastCumulative);
    _snap(maxOffset());
    _holdUntil = DateTime.now().add(const Duration(seconds: 8));
    showToast('已跳到末尾（共 ${br.lines.length} 行）');
  }

  void reset() {
    jumpToTop();
  }

  /// 稿件更新后重建索引
  void reloadScript() {
    final index = ScriptIndex(script.content);
    _scriptIndex = index;
    _engine = FollowEngine(script.content);
    _scriptKeys = index.tokenKeys;
    breakResult = null;
    reset();
    if (viewportSize != Size.zero) {
      updateLayout(viewportSize, safeAreaTop);
    }
  }

  // MARK: - 设置同步（设置页 / 面板共享同一个 SettingsStore）

  void _onSettingsChanged() {
    final s = _settings;
    if ((s.fontSize - fontSize).abs() > 0.0001) setFontSize(s.fontSize);
    if ((s.lineHeightRatio - lineHeightRatio).abs() > 0.0001) setLineHeightRatio(s.lineHeightRatio);
    if ((s.textMargin - textMargin).abs() > 0.0001) setTextMargin(s.textMargin);
    final align = PrompterTextAlign.fromRaw(s.textAlign);
    if (align != textAlign) setTextAlign(align);
    if (s.autoLineBreak != autoLineBreak) setAutoLineBreak(s.autoLineBreak);
    if ((s.autoSpeed - autoSpeed).abs() > 0.001) setAutoSpeed(s.autoSpeed);
    if ((s.featherFraction - featherFraction).abs() > 0.001) setFeatherFraction(s.featherFraction);
    if ((s.readLineFraction - readLineFraction).abs() > 0.0005) setReadLineFraction(s.readLineFraction);
    if ((s.panelOpacity - panelOpacity).abs() > 0.001) setPanelOpacity(s.panelOpacity);
    if (s.panelHeightLevel != panelHeightLevel) setPanelHeightLevel(s.panelHeightLevel);
    if (s.mirrorH != mirrorH) {
      mirrorH = s.mirrorH;
      _notify();
    }
    if (s.mirrorV != mirrorV) {
      mirrorV = s.mirrorV;
      _notify();
    }
  }

  // MARK: - 诊断探针（测试 / 调试用）

  /// 探针字符串（与 iOS DEBUG 探针同口径）：offset-N cursor-M run-… lines-K
  String get probeLabel =>
      'offset-${scrollOffset.truncate()} cursor-${_engine.cursor} run-$isRunning '
      'mode-${isAutoScrolling ? '固定速度' : '语音跟读'} lines-${breakResult?.lines.length ?? -1}';

  /// 供测试读取：当前 FollowEngine（游标 / 状态）
  FollowEngine get engine => _engine;
  ScriptIndex get scriptIndex => _scriptIndex;
  int get layoutRevision => _layoutRevision;
  double get physicsOffset => _physics.offset;
  double? get snapTarget => _snapTarget;

  @override
  void dispose() {
    _disposed = true;
    _toastTimer?.cancel();
    _reconnectTimer?.cancel();
    _voiceGeneration++;
    _ticker?.stop();
    _ticker?.dispose();
    _ticker = null;
    _driver?.stop();
    _settings.removeListener(_onSettingsChanged);
    renderState.dispose();
    super.dispose();
  }
}

class _CanvasSignature {
  final int layoutRev;
  final int cursorLine;
  final bool showBar;
  final int readBoundary;
  final bool running;

  const _CanvasSignature({
    this.layoutRev = -1,
    this.cursorLine = -1,
    this.showBar = true,
    this.readBoundary = -1,
    this.running = false,
  });

  @override
  bool operator ==(Object other) =>
      other is _CanvasSignature &&
      other.layoutRev == layoutRev &&
      other.cursorLine == cursorLine &&
      other.showBar == showBar &&
      other.readBoundary == readBoundary &&
      other.running == running;

  @override
  int get hashCode => Object.hash(layoutRev, cursorLine, showBar, readBoundary, running);
}
