import 'dart:io';

import 'package:cue_engine/cue_engine.dart';
import 'package:cueline/app/settings_store.dart';
import 'package:cueline/models/script_item.dart';
import 'package:cueline/prompter/prompter_view_model.dart';
import 'package:cueline/prompter/speech_driver.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// App 层契约测试（Flutter 版）：对应 iOS `CueCore/Tests/CueCoreTests/AppLayerContractTests.swift` 的 12 条。
///
/// 口径说明（M3）：iOS 的 12 条分两类——
/// - 8 条可用行为测试等价重写：A2（就绪 / 极简对齐）、A4（画布接 VM，见 prompter_page_test）、
///   A5（工具键真动作，见 prompter_page_test）、A6（阅读行口径统一）、A9 / A10（跟读常驻 + 重连保游标）、
///   A11（跳转保持期 8 秒）、A12（稿件键 token 域）；
/// - 4 条是原生语音后端（SpeechBackend.swift：A1 音量节流、A3 下载进度、A7 麦克风 tap 日志、
///   A8 音频会话模式）的源码契约：M4 原生插件 `cueline_native` 落地后改为对插件 iOS 源码断言
///   （见文件末尾「A1 / A3 / A7 / A8」一条）。

String _source(String relative) => File(relative).readAsStringSync();

/// 原生插件 iOS 源码（apps/mobile 测试工作目录 → ../../packages/cueline_native/...）
String _sourcePlugin(String file) => File(
  '../../packages/cueline_native/ios/cueline_native/Sources/cueline_native/$file',
).readAsStringSync();

class _FakeDriver implements SpeechDriver {
  bool startResult = true;
  int startCalls = 0;
  int stopCalls = 0;
  void Function(String)? _onCumulative;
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
    _onReady = onReady;
    _onError = onError;
    _onFinal = onFinal;
    return startResult;
  }

  @override
  void stop() => stopCalls++;

  void emitReady() => _onReady!();
  void emitCumulative(String t) => _onCumulative!(t);
  void emitError(String m) => _onError!(m);
  void emitFinal() => _onFinal!();
}

Future<(PrompterViewModel, SettingsStore)> _vm({
  String content = '大家好，欢迎来到今天的节目。',
  SpeechDriverFactory? speechFactory,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final store = SettingsStore(prefs);
  final vm = PrompterViewModel(
    script: ScriptItem(title: '契约稿', content: content),
    settings: store,
    speechFactory: speechFactory,
  );
  vm.updateLayout(const Size(402, 874), 59);
  addTearDown(vm.dispose);
  return (vm, store);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('A2 — 启动期不假显示已开启；跟读走极简 FollowMatcher.follow，严禁全文对齐 consumeFull', () async {
    final vmSrc = _source('lib/prompter/prompter_view_model.dart');
    expect(vmSrc.contains('正在准备'), true, reason: '启动期 UI 必须显示准备中状态');
    expect(vmSrc.contains('consumeFull'), false, reason: '严禁全文对齐 consumeFull');
    expect(vmSrc.contains('FollowMatcher.follow'), true, reason: '必须走极简 FollowMatcher 对齐');

    // 行为：没有原生语音插件（M3）时不假装开启
    final (vm, _) = await _vm();
    vm.startVoice();
    expect(vm.isRunning, false);
    expect(vm.isEngineActive, false);
    expect(vm.statusMessage, isNotEmpty);
  });

  test('A6 — 阅读行位置口径统一：targetOffset 复用 readLineOffset（锚点比例 × 画布高）', () async {
    final (vm, _) = await _vm();
    expect(vm.scrollAnchorY, closeTo(vm.readLineOffset() - vm.contentTopPad, 1e-9));
    expect(vm.contentTopPad, vm.readLineOffset());
    expect(vm.targetOffset(), ScrollTarget.anchorOffset(
      line: vm.lineOfCursor,
      lineHeight: vm.lineHeight,
      anchorY: vm.scrollAnchorY,
      maxOffset: vm.maxOffset(),
    ));
    // 拖动锚点比例 → 阅读行位置跟随（0.56 → 0.40）
    vm.setReadLineFraction(0.40);
    expect(vm.readLineOffset(), closeTo(vm.canvasHeight * 0.40, 1e-6));
    expect(vm.scrollAnchorY, closeTo(0, 1e-9), reason: '内容顶留白 = 阅读行位置，滚动坐标锚点恒为 0');
  });

  test('A9 / A10 — 跟读常驻：出错 / 自然结束自动重连，保留游标与画布；只有用户手动关闭才停', () async {
    final vmSrc = _source('lib/prompter/prompter_view_model.dart');
    expect(vmSrc.contains('_userWantsVoice'), true);
    expect(vmSrc.contains('_handleFinalRestart'), true);

    final drivers = <_FakeDriver>[];
    final (vm, _) = await _vm(
      content: '大家好，欢迎来到今天的节目。感谢收看，我们下期再见。',
      speechFactory: ({List<String> contextualStrings = const []}) {
        final d = _FakeDriver();
        drivers.add(d);
        return d;
      },
    );
    fakeAsync((async) {
      vm.startVoice();
      // M4：原生语音异步就绪——start 受理后先处于准备态，onReady 到达才算开启
      expect(vm.isRunning, false);
      expect(vm.isVoicePreparing, true);
      drivers.last.emitReady();
      expect(vm.isRunning, true);
      drivers.last.emitCumulative('大家好欢迎来到');
      final cursor = vm.engine.cursor;
      expect(cursor, greaterThan(0));
      final offset = vm.scrollOffset;

      // 出错：只重置识别会话侧，游标 / 画布保留，1.5 秒后自动重连
      drivers.last.emitError('1110');
      expect(vm.isRunning, false);
      expect(vm.engine.cursor, cursor);
      expect(vm.scrollOffset, offset);
      expect(vm.statusMessage, contains('正在自动恢复'));
      async.elapse(const Duration(milliseconds: 1600));
      expect(drivers.length, 2);
      drivers.last.emitReady();
      expect(vm.isRunning, true);
      expect(vm.engine.cursor, cursor);

      // 自然结束：0.3 秒后自动重连
      drivers.last.emitFinal();
      expect(vm.isRunning, false);
      expect(vm.engine.cursor, cursor);
      async.elapse(const Duration(milliseconds: 400));
      expect(drivers.length, 3);
      drivers.last.emitReady();
      expect(vm.isRunning, true);

      // 用户手动关闭：停掉且不再重连
      vm.stopVoice();
      async.elapse(const Duration(seconds: 3));
      expect(drivers.length, 3);
      expect(vm.isRunning, false);
    });
  });

  test('A11 — 回到开头 / 结尾（含重置）的保持期是 8 秒，保持期内跟读不推进', () async {
    expect(PrompterViewModel.jumpHoldInterval, 8);
    final (vm, _) = await _vm();
    vm.jumpToEnd();
    final end = vm.engine.cursor;
    vm.handleCumulative('大家好', now: DateTime.now().add(const Duration(seconds: 3)));
    expect(vm.engine.cursor, end, reason: '3 秒时仍在保持期');

    vm.jumpToTop();
    vm.handleCumulative('大家好', now: DateTime.now().add(const Duration(seconds: 7)));
    expect(vm.engine.cursor, 0, reason: '7 秒时仍在保持期');
    vm.handleCumulative('大家好', now: DateTime.now().add(const Duration(seconds: 9)));
    expect(vm.engine.cursor, 3, reason: '8 秒后恢复正常跟读');
    vm.stopTicking();
  });

  test('A12 — 稿件键取 token 级（ScriptIndex.tokenKeys），英文整词不错位', () async {
    final vmSrc = _source('lib/prompter/prompter_view_model.dart');
    expect(vmSrc.contains('FollowMatcher.keys(script.content)'), false,
        reason: '稿件键不得按字符数键');
    expect(vmSrc.contains('_scriptIndex.tokenKeys'), true);
    expect(vmSrc.contains('FollowMatcher.keys(text)'), true);

    final (vm, _) = await _vm(content: '欢迎使用 CueLine 2026 提词器');
    expect(vm.scriptIndex.tokenKeys.length, vm.scriptIndex.tokens.length);
    expect(
      vm.scriptIndex.tokenKeys,
      ['huan', 'ying', 'shi', 'yong', 'cueline', 'er', 'ling', 'er', 'liu', 'ti', 'ci', 'qi'],
    );
    vm.handleCumulative('欢迎使用CueLine');
    expect(vm.engine.cursor, 5);
    expect(vm.scriptIndex.tokens[vm.engine.cursor - 1].key, 'cueline');
  });

  test('A1 / A3 / A7 / A8 — 原生语音后端源码契约（M4 插件复用参照版 SpeechBackend.swift）', () {
    final src = _sourcePlugin('SpeechBackend.swift');
    // A1：音量节流时间戳不得是 static 共享（且不得与局部快照混用）→ 用每次启动独立的 MicThrottleState
    expect(src.contains('static var lastLevelSentAt'), false);
    expect(src.contains('let lastSent = Self.lastLevelSentAt'), false);
    expect(src.contains('MicThrottleState'), true);
    expect(src.contains('MicLevel.peak'), true);
    // A3：模型下载进度不得再除以 totalUnitCount（SFSpeech 路径无下载进度换算）
    expect(src.contains('fractionCompleted) / total'), false);
    // A7：麦克风 tap 失败 / 就绪必须可诊断
    expect(src.contains('engine.start()'), true);
    expect(src.contains('print("[CueLine]'), true);
    expect(src.contains('tap 已就绪') || src.contains('麦克风 tap 启动'), true);
    // A8：共享音频会话必须 .videoRecording 模式；严禁 .measurement；相机不得覆盖应用音频会话
    expect(src.contains('mode: .videoRecording'), true);
    expect(src.contains('mode: .measurement'), false);
    final camera = _sourcePlugin('CameraManager.swift');
    expect(camera.contains('automaticallyConfiguresApplicationAudioSession = false'), true);
    expect(camera.contains('automaticallyConfiguresApplicationAudioSession = true'), false);
  });
}
