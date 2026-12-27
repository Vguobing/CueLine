import 'package:cue_engine/cue_engine.dart';
import 'package:cueline/app/settings_store.dart';
import 'package:cueline/data/sample_scripts.dart';
import 'package:cueline/models/script_item.dart';
import 'package:cueline/prompter/line_breaker.dart';
import 'package:cueline/prompter/prompter_view_model.dart';
import 'package:cueline/prompter/speech_driver.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 测试用屏幕：iPhone 18 Pro 竖屏逻辑尺寸（402 × 874，顶部安全区 59）
const Size kScreen = Size(402, 874);
const double kSafeTop = 59;

Future<(PrompterViewModel, SettingsStore)> makeVm({
  String? content,
  Map<String, Object> initial = const {},
  SpeechDriverFactory? speechFactory,
}) async {
  SharedPreferences.setMockInitialValues(initial);
  final prefs = await SharedPreferences.getInstance();
  final store = SettingsStore(prefs);
  final vm = PrompterViewModel(
    script: ScriptItem(title: '测试稿', content: content ?? kSampleScripts[0].$2),
    settings: store,
    speechFactory: speechFactory,
  );
  vm.updateLayout(kScreen, kSafeTop);
  addTearDown(vm.dispose);
  return (vm, store);
}

class _FakeDriver implements SpeechDriver {
  bool startResult = true;
  int startCalls = 0;
  int stopCalls = 0;
  void Function(String)? _onCumulative;
  void Function(double)? _onLevel;
  void Function()? _onReady;
  void Function(String)? _onError;
  void Function()? _onFinal;

  @override
  bool start({
    required void Function(String cumulative) onCumulative,
    required void Function(double peak) onLevel,
    required void Function() onReady,
    required void Function(String message) onError,
    required void Function() onFinal,
  }) {
    startCalls++;
    _onCumulative = onCumulative;
    _onLevel = onLevel;
    _onReady = onReady;
    _onError = onError;
    _onFinal = onFinal;
    return startResult;
  }

  @override
  void stop() => stopCalls++;

  void emitReady() => _onReady!();
  void emitCumulative(String t) => _onCumulative!(t);
  void emitLevel(double v) => _onLevel!(v);
  void emitError(String m) => _onError!(m);
  void emitFinal() => _onFinal!();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('布局几何', () {
    test('浮窗尺寸 / 画布高 / 锚点 / 最大偏移 与 iOS 口径一致', () async {
      final (vm, _) = await makeVm();
      expect(vm.panelSize.width, 386); // min(max(1, 402-16), 560)
      expect(vm.panelSize.height, closeTo(874 * 0.27, 1e-6)); // 中档 27%
      expect(vm.panelLeadingPadding, 8);
      expect(vm.statusAreaHeight, 59);
      expect(vm.panelTopMin, 65);
      expect(vm.panelTopPadding, 65);
      expect(vm.canvasHeight, closeTo(vm.panelSize.height - 16 - 8, 1e-6));
      expect(vm.readLineOffset(), closeTo(vm.canvasHeight * 0.56, 1e-6));
      expect(vm.scrollAnchorY, closeTo(0, 1e-9));
      final lines = vm.breakResult!.lines.length;
      expect(lines, greaterThan(3), reason: '示例稿应能折出多行');
      expect(vm.maxOffset(), closeTo((lines - 1) * vm.lineHeight, 1e-6));
      expect(vm.targetOffset(), 0);
      expect(vm.continuousTargetOffset(), 0);
      expect(vm.scrollOffset, 0);
      expect(vm.snapTarget, null);
    });

    test('字号 / 行高 / 边距 / 对齐 / 断行：夹取范围并写回设置', () async {
      final (vm, store) = await makeVm();
      vm.setFontSize(60);
      expect(vm.fontSize, 44);
      expect(store.fontSize, 44);
      vm.setFontSize(10);
      expect(vm.fontSize, 18);
      vm.setFontSize(33.4);
      expect(vm.fontSize, 33);
      expect(store.fontSize, 33);

      vm.setLineHeightRatio(9);
      expect(vm.lineHeightRatio, 2.0);
      vm.setLineHeightRatio(1.0 + 0.05);
      expect(vm.lineHeightRatio, closeTo(1.05, 1e-9));
      expect(store.lineHeightRatio, closeTo(1.05, 1e-9));

      vm.setTextMargin(0.5);
      expect(vm.textMargin, 0.30);
      vm.setTextMargin(0.1 + 0.01);
      expect(vm.textMargin, closeTo(0.11, 1e-9));
      vm.setTextMargin(-0.1);
      expect(vm.textMargin, 0);
      expect(store.textMargin, 0);

      final revBefore = vm.layoutRevision;
      vm.setTextAlign(PrompterTextAlign.center);
      expect(vm.textAlign, PrompterTextAlign.center);
      expect(store.textAlign, 'center');
      expect(vm.layoutRevision, greaterThan(revBefore));

      vm.setAutoLineBreak(false);
      expect(vm.autoLineBreak, false);
      expect(store.autoLineBreak, false);
      vm.setAutoLineBreak(true);
      expect(store.autoLineBreak, true);

      vm.setAutoSpeed(999);
      expect(vm.autoSpeed, 180);
      expect(vm.speedLevel, 30);
      vm.setAutoSpeed(0);
      expect(vm.autoSpeed, 6);
      expect(vm.speedLevel, 1);
      vm.setAutoSpeed(78);
      expect(vm.speedLevel, 13);
      vm.adjustSpeedLevel(1);
      expect(vm.autoSpeed, 84);
      expect(store.autoSpeed, 84);
      vm.adjustSpeedLevel(100);
      expect(vm.speedLevel, 30);
      expect(vm.autoSpeed, 180);

      vm.setFeatherFraction(9);
      expect(vm.featherFraction, 0.5);
      expect(store.featherFraction, 0.5);
      vm.setFeatherFraction(0.01);
      expect(vm.featherFraction, 0.06);

      vm.setReadLineFraction(0.9);
      expect(vm.readLineFraction, 0.70);
      expect(store.readLineFraction, 0.70);
      expect(vm.readLineOffset(), closeTo(vm.canvasHeight * 0.70, 1e-6));
      vm.setReadLineFraction(0.1);
      expect(vm.readLineFraction, 0.35);
    });

    test('外观：浓度 / 高度档位 步进与夹取', () async {
      final (vm, store) = await makeVm();
      vm.setPanelOpacity(0.35 - 0.05);
      expect(vm.panelOpacity, closeTo(0.30, 1e-9));
      vm.setPanelOpacity(1.5);
      expect(vm.panelOpacity, 1.0);
      vm.setPanelOpacity(0.1);
      expect(vm.panelOpacity, 0.30);
      expect(store.panelOpacity, 0.30);

      vm.setPanelHeightLevel(2);
      expect(vm.panelHeightLevel, 2);
      expect(store.panelHeightLevel, 2);
      expect(vm.panelSize.height, closeTo(874 * 0.33, 1e-6));
      vm.setPanelHeightLevel(0);
      expect(vm.panelSize.height, closeTo(874 * 0.21, 1e-6));
      vm.setPanelHeightLevel(9);
      expect(vm.panelHeightLevel, 2);
    });

    test('拖动浮窗：默认最多下移 180pt，位置记忆写回设置；展开面板后可用空间变小', () async {
      final (vm, store) = await makeVm();
      vm.movePanel(const Offset(0, 500));
      expect(vm.panelTopOffset, 180);
      vm.endPanelDrag();
      expect(store.panelTopOffset, 180);
      expect(vm.panelTopPadding, 65 + 180);

      vm.movePanel(const Offset(0, -1000));
      expect(vm.panelTopOffset, 0);
      vm.endPanelDrag();
      expect(store.panelTopOffset, 0);

      // 展开排版面板（230pt）：874 - (230+230) - 235.98 - 65 < 180
      vm.setExpandedPanelReserve(230);
      final available = 874 - (230 + 230) - vm.panelSize.height - 65;
      vm.movePanel(const Offset(0, 500));
      expect(vm.panelTopOffset, closeTo(available, 1e-6));
      vm.endPanelDrag();
      vm.setExpandedPanelReserve(0);
      expect(vm.panelTopOffset, closeTo(available, 1e-6), reason: '收起面板不改已记住的位置');
      vm.movePanel(const Offset(0, 0));
      expect(vm.panelTopOffset, closeTo(available, 1e-6));
    });

    test('设置页改动 → VM 同源同步', () async {
      final (vm, store) = await makeVm();
      store.setFontSize(40);
      expect(vm.fontSize, 40);
      store.setAutoLineBreak(false);
      expect(vm.autoLineBreak, false);
      store.setMirrorH(true);
      expect(vm.mirrorH, true);
      store.setMirrorV(true);
      expect(vm.mirrorV, true);
      store.setPanelHeightLevel(2);
      expect(vm.panelHeightLevel, 2);
      store.setReadLineFraction(0.60);
      expect(vm.readLineFraction, 0.60);
    });
  });

  group('全屏提词台', () {
    test('大字号全屏排版：不改写用户保存的显示设置', () async {
      final (vm, store) = await makeVm();
      vm.setStageMode(true);
      expect(vm.effectiveFontSize, closeTo(402 * 0.11, 1e-6));
      expect(vm.effectiveLineHeightRatio, 1.2);
      expect(vm.lineHeight, closeTo(402 * 0.11 * 1.2, 1e-6));
      expect(vm.effectiveTextMargin, 0.08);
      expect(vm.stageTopInset, 59 + 44);
      expect(vm.canvasHeight, closeTo(874 - (59 + 44) - 150, 1e-6));
      expect(vm.lineHeightRatio, 1.15, reason: '用户设置不变');
      expect(store.lineHeightRatio, 1.15);
      expect(store.textMargin, 0.10);

      vm.setStageMode(false);
      expect(vm.effectiveFontSize, 33);
      expect(vm.lineHeight, closeTo(33 * 1.15, 1e-6));
    });
  });

  group('手动滚动（验收：手动滚动 offset 用例）', () {
    test('滑到第 5 行停稳 → 游标接管到该行行首 → 弹簧吸附到该行锚点', () async {
      final (vm, _) = await makeVm();
      final hooked = <double>[];
      vm.attachCanvas(scrollTo: hooked.add);
      final br = vm.breakResult!;
      final lh = vm.lineHeight;
      final offset = lh * 5 + 4; // 锚点落在第 5 行
      vm.userScrollBegan();
      vm.canvasOffsetChanged(offset);
      expect(vm.scrollOffset, offset);
      vm.userScrollSettled(offset);

      final line = ScrollTarget.anchorLine(
        offset: offset,
        anchorY: vm.scrollAnchorY,
        lineHeight: lh,
        lineCount: br.lines.length,
      );
      expect(line, 5);
      expect(vm.engine.cursor, br.lines[line].first, reason: '游标接管到锚点所在行行首');
      expect(vm.snapTarget, closeTo(lh * line, 1e-6));
      expect(vm.renderState.value!.cursorLine, line, reason: '高亮条移到新阅读行');

      var t = DateTime(2026, 1, 1, 12);
      vm.tick(now: t);
      for (var i = 0; i < 300 && vm.snapTarget != null; i++) {
        t = t.add(const Duration(milliseconds: 16));
        vm.tick(now: t);
      }
      expect(vm.snapTarget, isNull, reason: '弹簧收敛后清除吸附目标');
      expect(vm.physicsOffset, closeTo(lh * line, 0.5));
      expect(vm.scrollOffset, closeTo(lh * line, 0.5));
      expect(hooked.last, closeTo(vm.scrollOffset, 1e-9), reason: '物理偏移已推给画布');
      vm.stopTicking();
    });

    test('位移不足 2pt 视为误触：不接管游标、不吸附', () async {
      final (vm, _) = await makeVm();
      vm.userScrollBegan();
      vm.canvasOffsetChanged(1);
      vm.userScrollSettled(1);
      expect(vm.engine.cursor, 0);
      expect(vm.snapTarget, isNull);
      expect(vm.physicsOffset, 1);
      expect(vm.scrollOffset, 1);
    });

    test('拖过头（越界 / 回弹区）：回到夹取范围，不接管游标', () async {
      final (vm, _) = await makeVm();
      vm.userScrollBegan();
      vm.userScrollSettled(-40);
      expect(vm.snapTarget, isNull);
      expect(vm.physicsOffset, 0);
      expect(vm.engine.cursor, 0);

      vm.userScrollBegan();
      vm.userScrollSettled(vm.maxOffset() + 100);
      expect(vm.snapTarget, isNull);
      expect(vm.physicsOffset, closeTo(vm.maxOffset(), 1e-6));
      expect(vm.engine.cursor, 0);
    });

    test('稿件不足一屏：手动滚动不接管、自动滚动弹提示', () async {
      final (vm, _) = await makeVm(content: '你好。');
      expect(vm.maxOffset(), 0);
      vm.userScrollBegan();
      vm.userScrollSettled(30);
      expect(vm.engine.cursor, 0);
      expect(vm.physicsOffset, 0);
      vm.toggleAutoScroll();
      expect(vm.isAutoScrolling, false);
      expect(vm.toast, '稿件不足一屏，无需滚动');
    });
  });

  group('复位 / 结尾 / 匀速自动滚动', () {
    test('jumpToEnd：游标到尾、吸附到最大偏移、提示行数；保持期 8 秒内跟读不推进', () async {
      final (vm, _) = await makeVm();
      expect(PrompterViewModel.jumpHoldInterval, 8);
      vm.jumpToEnd();
      final lastToken = vm.scriptIndex.tokens.length - 1;
      expect(vm.engine.cursor, lastToken);
      expect(vm.snapTarget, closeTo(vm.maxOffset(), 1e-6));
      expect(vm.toast, '已跳到末尾（共 ${vm.breakResult!.lines.length} 行）');

      // 保持期内：识别内容不推进游标
      vm.handleCumulative('大家好欢迎来到今天的直播间');
      expect(vm.engine.cursor, lastToken);

      // 复位回开头
      vm.jumpToTop();
      expect(vm.engine.cursor, 0);
      expect(vm.snapTarget, 0);
      expect(vm.toast, '已回到开头');
      vm.handleCumulative('大家好');
      expect(vm.engine.cursor, 0, reason: '保持期内不动');
      // 过了保持期：正常跟读推进
      vm.handleCumulative('大家好', now: DateTime.now().add(const Duration(seconds: 9)));
      expect(vm.engine.cursor, 3);
      vm.stopTicking();
    });

    test('匀速自动滚动：tick 按 autoSpeed 匀速推进并写画布；再点停止', () async {
      final (vm, _) = await makeVm();
      final hooked = <double>[];
      vm.attachCanvas(scrollTo: hooked.add);
      vm.toggleAutoScroll();
      expect(vm.isAutoScrolling, true);
      var t = DateTime(2026, 1, 1, 12);
      vm.tick(now: t); // 首帧 dt = 1/120
      expect(vm.scrollOffset, closeTo(78 / 120, 1e-6));
      t = t.add(const Duration(milliseconds: 50));
      vm.tick(now: t); // + 78 × 0.05
      expect(vm.scrollOffset, closeTo(78 / 120 + 3.9, 1e-6));
      expect(hooked.last, closeTo(vm.scrollOffset, 1e-9));

      // 滚过行边界后游标随偏移接管
      final lh = vm.lineHeight;
      t = t.add(const Duration(seconds: 3));
      vm.tick(now: t); // dt 超 0.1 按 1/120
      for (var i = 0; i < 40; i++) {
        t = t.add(const Duration(milliseconds: 50));
        vm.tick(now: t);
      }
      expect(vm.scrollOffset, greaterThan(lh * 2));
      expect(vm.engine.cursor, greaterThan(0), reason: '偏移越过阅读行 → 游标跟进');

      vm.toggleAutoScroll();
      expect(vm.isAutoScrolling, false);
      expect(vm.isRunning, false, reason: '匀速滚动独立于语音跟读');
      vm.stopTicking();
    });

    test('已在末尾再点播放：从头开始滚', () async {
      final (vm, _) = await makeVm();
      vm.jumpToEnd();
      var t = DateTime(2026, 1, 1, 12);
      vm.tick(now: t);
      for (var i = 0; i < 300 && vm.snapTarget != null; i++) {
        t = t.add(const Duration(milliseconds: 16));
        vm.tick(now: t);
      }
      expect(vm.physicsOffset, closeTo(vm.maxOffset(), 0.5));
      vm.toggleAutoScroll();
      expect(vm.isAutoScrolling, true);
      expect(vm.physicsOffset, 0);
      expect(vm.engine.cursor, 0);
      expect(vm.scrollOffset, 0);
      vm.stopTicking();
    });

    test('滚到底自动暂停', () async {
      final (vm, _) = await makeVm();
      vm.toggleAutoScroll();
      var t = DateTime(2026, 1, 1, 12);
      for (var i = 0; i < 2000 && vm.isAutoScrolling; i++) {
        t = t.add(const Duration(milliseconds: 50));
        vm.tick(now: t);
      }
      expect(vm.isAutoScrolling, false);
      expect(vm.physicsOffset, closeTo(vm.maxOffset(), 1e-6));
      vm.stopTicking();
    });
  });

  group('跟读链路（引擎 + 语音驱动注入）', () {
    test('无语音驱动（M3）：startVoice 只给 M4 提示，不假装已开启', () async {
      final (vm, _) = await makeVm();
      expect(vm.hasSpeechDriver, false);
      vm.startVoice();
      expect(vm.isRunning, false);
      expect(vm.isVoicePreparing, false);
      expect(vm.statusMessage, '语音识别将在 M4 接入（原生插件）');
    });

    test('handleCumulative：窄窗口对齐推进游标，渲染状态同步', () async {
      final (vm, _) = await makeVm();
      vm.handleCumulative('大家好');
      expect(vm.engine.cursor, 3);
      expect(vm.renderState.value!.cursorLine, vm.lineOfCursor);
      vm.handleCumulative('大家好乱七八糟');
      expect(vm.engine.cursor, 3, reason: '噪声不推进');
    });

    test('英文稿按 token 级键对齐（A12：scriptKeys 取 tokenKeys）', () async {
      final (vm, _) = await makeVm(content: 'hello world 你好世界');
      expect(vm.scriptIndex.tokens.length, greaterThan(4));
      // 英文整词 1 token 1 键：hello / world / 你 / 好 → 4 键，推进到 4（按字符数键会错位）
      expect(vm.scriptIndex.tokens.take(4).map((t) => t.key).toList(), ['hello', 'world', 'ni', 'hao']);
      vm.handleCumulative('hello world 你好');
      expect(vm.engine.cursor, 4);
    });

    test('语音驱动：开启 toast / 出错自动重连保留游标与偏移 / 自然结束重连 / 手动关闭才停', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = SettingsStore(prefs);
      final drivers = <_FakeDriver>[];
      final vm = PrompterViewModel(
        script: ScriptItem(title: 't', content: '大家好，欢迎来到今天的节目。'),
        settings: store,
        speechFactory: ({List<String> contextualStrings = const []}) {
          final d = _FakeDriver();
          drivers.add(d);
          return d;
        },
      );
      vm.updateLayout(kScreen, kSafeTop);
      addTearDown(vm.dispose);
      expect(vm.hasSpeechDriver, true);

      fakeAsync((async) {
        vm.startVoice();
        expect(drivers.length, 1);
        expect(drivers[0].startCalls, 1);
        // M4：原生语音异步就绪——start 受理后先是准备态，onReady 到达才开启
        expect(vm.isVoicePreparing, true);
        expect(vm.isRunning, false);
        expect(vm.isEngineActive, false);
        expect(vm.statusMessage, '正在准备语音识别…');
        expect(vm.toast, '');
        drivers[0].emitReady();
        expect(vm.isVoicePreparing, false);
        expect(vm.isRunning, true);
        expect(vm.isEngineActive, true);
        expect(vm.toast, '语音跟踪已开启');

        // 音量回调 → micLevel
        drivers[0].emitLevel(0.2);
        expect(vm.micLevel, greaterThan(0));

        drivers[0].emitCumulative('大家好');
        expect(vm.engine.cursor, 3);
        final offsetBefore = vm.scrollOffset;

        // 识别出错：不重置游标与画布，1.5 秒后自动重连
        drivers[0].emitError('1110');
        expect(vm.isRunning, false);
        expect(vm.statusMessage, contains('正在自动恢复'));
        expect(vm.engine.cursor, 3, reason: '重连不得把游标拉回开头');
        expect(vm.scrollOffset, offsetBefore);
        async.elapse(const Duration(milliseconds: 1600));
        expect(drivers.length, 2);
        expect(vm.isRunning, false, reason: '重连驱动未就绪前仍为准备态');
        drivers[1].emitReady();
        expect(vm.isRunning, true);
        expect(vm.engine.cursor, 3);

        // 自然结束：0.3 秒后自动重连
        drivers[1].emitFinal();
        expect(vm.isRunning, false);
        expect(vm.engine.cursor, 3);
        async.elapse(const Duration(milliseconds: 400));
        expect(drivers.length, 3);
        drivers[2].emitReady();
        expect(vm.isRunning, true);

        // 用户手动关闭：停止且不再自动重连
        vm.stopVoice();
        expect(vm.isRunning, false);
        expect(drivers[2].stopCalls, greaterThanOrEqualTo(1));
        async.elapse(const Duration(seconds: 2));
        expect(drivers.length, 3);
        expect(vm.isRunning, false);
      });
    });

    test('连续启动失败 4 次后停止自动重试；手动再点语音开关可重新尝试', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = SettingsStore(prefs);
      final drivers = <_FakeDriver>[];
      final vm = PrompterViewModel(
        script: ScriptItem(title: 't', content: '大家好，欢迎来到今天的节目。'),
        settings: store,
        speechFactory: ({List<String> contextualStrings = const []}) {
          final d = _FakeDriver()..startResult = false;
          drivers.add(d);
          return d;
        },
      );
      vm.updateLayout(kScreen, kSafeTop);
      addTearDown(vm.dispose);

      fakeAsync((async) {
        vm.startVoice();
        expect(drivers.length, 1);
        expect(vm.statusMessage, contains('正在自动恢复'));
        async.elapse(const Duration(milliseconds: 1600)); // 第 2 次
        async.elapse(const Duration(milliseconds: 1600)); // 第 3 次
        expect(drivers.length, 3);
        async.elapse(const Duration(milliseconds: 1600)); // 第 4 次 → 达到上限
        expect(drivers.length, 4);
        expect(vm.isVoicePreparing, false);
        expect(vm.isRunning, false);
        expect(vm.statusMessage, '语音识别无法启动：请检查麦克风权限与系统语音识别是否可用');
        async.elapse(const Duration(seconds: 5));
        expect(drivers.length, 4, reason: '达到上限后不再自动重连');
        // 用户手动重开：计数清零重新尝试
        vm.startVoice();
        expect(drivers.length, 5);
      });
    });

    test('就绪后没产出文字就出错（如系统识别器缺语言包）：同样计入启动失败，4 次后停止重试', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = SettingsStore(prefs);
      final drivers = <_FakeDriver>[];
      final vm = PrompterViewModel(
        script: ScriptItem(title: 't', content: '大家好，欢迎来到今天的节目。'),
        settings: store,
        speechFactory: ({List<String> contextualStrings = const []}) {
          final d = _FakeDriver();
          drivers.add(d);
          return d;
        },
      );
      vm.updateLayout(kScreen, kSafeTop);
      addTearDown(vm.dispose);

      fakeAsync((async) {
        vm.startVoice();
        for (var attempt = 1; attempt <= 4; attempt++) {
          expect(drivers.length, attempt);
          drivers.last.emitReady();
          expect(vm.isRunning, true);
          drivers.last.emitError('Android SpeechRecognizer 错误码 12');
          expect(vm.isRunning, false);
          if (attempt < 4) {
            expect(vm.statusMessage, contains('正在自动恢复'));
            async.elapse(const Duration(milliseconds: 1600));
          }
        }
        expect(vm.isVoicePreparing, false);
        expect(vm.statusMessage, '语音识别无法启动：请检查麦克风权限与系统语音识别是否可用');
        async.elapse(const Duration(seconds: 5));
        expect(drivers.length, 4, reason: '就绪后立刻出错也不得无限重连');
      });
    });

    test('权限被拒（permission-denied）：提示去系统设置，停止自动重连', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = SettingsStore(prefs);
      final drivers = <_FakeDriver>[];
      final vm = PrompterViewModel(
        script: ScriptItem(title: 't', content: '大家好，欢迎来到今天的节目。'),
        settings: store,
        speechFactory: ({List<String> contextualStrings = const []}) {
          final d = _FakeDriver();
          drivers.add(d);
          return d;
        },
      );
      vm.updateLayout(kScreen, kSafeTop);
      addTearDown(vm.dispose);

      fakeAsync((async) {
        vm.startVoice();
        drivers.last.emitError('permission-denied');
        expect(vm.permissionDenied, true);
        expect(vm.statusMessage, '麦克风或语音识别权限被拒绝');
        expect(vm.isRunning, false);
        expect(vm.isVoicePreparing, false);
        async.elapse(const Duration(seconds: 3));
        expect(drivers.length, 1, reason: '权限被拒后不自动重连');
      });
    });

    test('稿件词表：稀有词按显示长度降序前 60 传给驱动（contextualStrings）', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = SettingsStore(prefs);
      final captured = <List<String>>[];
      final vm = PrompterViewModel(
        script: ScriptItem(title: 't', content: '你好 hello 世界 hello CueLine'),
        settings: store,
        speechFactory: ({List<String> contextualStrings = const []}) {
          captured.add(contextualStrings);
          return _FakeDriver();
        },
      );
      vm.updateLayout(kScreen, kSafeTop);
      addTearDown(vm.dispose);
      vm.startVoice();
      expect(captured.length, 1);
      // hello 出现 2 次（≤2 仍入选）；按显示长度降序：cueline(7，原文小写) 先于 hello(5)，其余单字
      expect(captured[0].first, 'cueline');
      expect(captured[0], contains('hello'));
      expect(captured[0].length, lessThanOrEqualTo(60));
    });
  });

  group('稿件更新', () {
    test('reloadScript：重建索引与断行，游标/滚动归零', () async {
      final (vm, _) = await makeVm();
      vm.handleCumulative('大家好');
      expect(vm.engine.cursor, 3);
      vm.script.content = '新的第一句话。\n新的第二句话。';
      vm.reloadScript();
      expect(vm.engine.cursor, 0);
      expect(vm.scrollOffset, 0);
      expect(vm.breakResult!.lineTexts.join(), contains('新的第一句话'));
      expect(vm.toast, '已回到开头');
      vm.stopTicking();
    });
  });
}
