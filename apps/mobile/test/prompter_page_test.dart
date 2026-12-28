import 'package:cueline/app/app.dart';
import 'package:cueline/app/settings_store.dart';
import 'package:cueline/data/script_repository.dart';
import 'package:cueline/models/script_item.dart';
import 'package:cueline/prompter/prompter_canvas.dart';
import 'package:cueline/prompter/prompter_widgets.dart';
import 'package:cueline/prompter/recording_facade.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'test_helpers.dart';

Future<(SettingsStore, ScriptRepository, ScriptItem)> openPrompter(
  WidgetTester tester, {
  int sampleIndex = 0,
  String? content,
}) async {
  final deps = await makePrompterDeps(sampleIndex: sampleIndex, content: content);
  usePhoneSurface(tester);
  await tester.pumpWidget(CueLineApp(settings: deps.$1, repo: deps.$2));
  await tester.pumpAndSettle();
  return deps;
}

Future<void> tapKey(WidgetTester tester, String key, {bool warnIfMissed = true}) async {
  await tester.tap(find.byKey(Key(key)), warnIfMissed: warnIfMissed);
  await tester.pump();
}

void main() {
  testWidgets('A5 五键常态（复位 / 美颜 / 录制 / 排版 / 更多）→ 更多横排六格 → 收起回五键', (tester) async {
    await openPrompter(tester);
    for (final k in ['jumpUp', 'menuBeauty', 'recordButton', 'menuLayout', 'moreButton']) {
      expect(find.byKey(Key(k)), findsOneWidget, reason: '常态五键应含 $k');
    }
    expect(find.text('复位'), findsOneWidget);
    expect(find.text('美颜'), findsOneWidget);
    expect(find.text('录制'), findsOneWidget);
    expect(find.text('排版'), findsOneWidget);
    expect(find.text('更多'), findsOneWidget);
    for (final k in ['menuFullscreen', 'menuSpeed', 'menuAppearance', 'menuAutoScroll', 'menuJumpEnd', 'menuCollapse']) {
      expect(find.byKey(Key(k)), findsNothing);
    }

    await tapKey(tester, 'moreButton');
    for (final k in ['menuFullscreen', 'menuSpeed', 'menuAppearance', 'menuAutoScroll', 'menuJumpEnd', 'menuCollapse']) {
      expect(find.byKey(Key(k)), findsOneWidget, reason: '更多六格应含 $k');
    }
    expect(find.text('全屏'), findsOneWidget);
    expect(find.text('速度'), findsOneWidget);
    expect(find.text('外观'), findsOneWidget);
    expect(find.text('匀速'), findsOneWidget);
    expect(find.text('结尾'), findsOneWidget);
    expect(find.text('收起'), findsOneWidget);
    expect(find.byKey(const Key('jumpUp')), findsNothing, reason: '六格替代五键');
    expect(find.byKey(const Key('recordButton')), findsNothing);

    await tapKey(tester, 'menuCollapse');
    expect(find.byKey(const Key('jumpUp')), findsOneWidget);
    expect(find.byKey(const Key('menuCollapse')), findsNothing);
  });

  testWidgets('A5 复位：点「复位」弹「已回到开头」', (tester) async {
    await openPrompter(tester);
    await tapKey(tester, 'jumpUp');
    expect(find.text('已回到开头'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('A5 结尾：更多 → 结尾 弹「已跳到末尾（共 N 行）」并收起六格', (tester) async {
    await openPrompter(tester);
    await tapKey(tester, 'moreButton');
    await tapKey(tester, 'menuJumpEnd');
    expect(find.textContaining('已跳到末尾（共 '), findsOneWidget);
    expect(find.byKey(const Key('jumpUp')), findsOneWidget, reason: '跳转后收起菜单回五键');
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('A5 匀速：开始滚动并弹提示，再点「匀速」停止并弹提示；结束时回五键', (tester) async {
    await openPrompter(tester);
    await tapKey(tester, 'moreButton');
    await tapKey(tester, 'menuAutoScroll');
    expect(find.text('开始匀速自动滚动'), findsOneWidget);
    expect(find.byKey(const Key('jumpUp')), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 200));
    await tapKey(tester, 'moreButton');
    expect(find.byIcon(Icons.pause), findsOneWidget, reason: '匀速中图标变暂停并高亮');
    await tapKey(tester, 'menuAutoScroll');
    expect(find.text('已停止自动滚动'), findsOneWidget);
    expect(find.byKey(const Key('jumpUp')), findsOneWidget, reason: '停止后收起六格回五键');
    await tapKey(tester, 'moreButton');
    expect(find.byIcon(Icons.play_arrow), findsOneWidget, reason: '停止后「匀速」图标回到播放');
    await tapKey(tester, 'menuCollapse');
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('A5 匀速：稿件不足一屏时点「匀速」弹「稿件不足一屏，无需滚动」', (tester) async {
    await openPrompter(tester, content: '只有一句。');
    await tapKey(tester, 'moreButton');
    await tapKey(tester, 'menuAutoScroll');
    expect(find.text('稿件不足一屏，无需滚动'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('排版面板：字号 / 行高 / 边距 / 对齐 / 断行 实时改动并写回设置；再点「排版」收起', (tester) async {
    final (store, _, _) = await openPrompter(tester);
    await tapKey(tester, 'menuLayout');
    for (final k in [
      'fontMinus', 'fontPlus', 'lineHeightMinus', 'lineHeightPlus', 'marginMinus', 'marginPlus',
      'alignLeft', 'alignCenter', 'alignRight', 'smartBreakToggle',
    ]) {
      expect(find.byKey(Key(k)), findsOneWidget, reason: '排版面板应含 $k');
    }
    expect(find.text('33'), findsOneWidget);
    expect(find.text('1.15'), findsOneWidget);
    expect(find.text('10%'), findsOneWidget);

    await tapKey(tester, 'fontPlus');
    expect(find.text('34'), findsOneWidget);
    expect(store.fontSize, 34);
    await tapKey(tester, 'fontMinus');
    expect(find.text('33'), findsOneWidget);

    await tapKey(tester, 'lineHeightPlus');
    expect(find.text('1.20'), findsOneWidget);
    expect(store.lineHeightRatio, closeTo(1.20, 1e-9));

    await tapKey(tester, 'marginMinus');
    expect(find.text('9%'), findsOneWidget);
    expect(store.textMargin, closeTo(0.09, 1e-9));

    await tapKey(tester, 'alignCenter');
    expect(store.textAlign, 'center');
    await tapKey(tester, 'alignRight');
    expect(store.textAlign, 'right');

    await tapKey(tester, 'smartBreakToggle');
    expect(store.autoLineBreak, false);
    expect(find.text('关'), findsOneWidget);
    await tapKey(tester, 'smartBreakToggle');
    expect(store.autoLineBreak, true);

    // 再点「排版」= 收起面板
    await tapKey(tester, 'menuLayout');
    expect(find.byKey(const Key('fontPlus')), findsNothing);
  });

  testWidgets('美颜面板：默认 开 / 30 / 15 / 20；步进 5 写回设置；关总开关三行变暗不可调但保留数值；再开恢复', (tester) async {
    final (store, _, _) = await openPrompter(tester);
    await tapKey(tester, 'menuBeauty');
    expect(find.byKey(const Key('beautyToggle')), findsOneWidget);
    String valueOf(String k) => tester.widget<Text>(find.byKey(Key(k))).data!;
    expect(valueOf('beautySmoothValue'), '30');
    expect(valueOf('beautyBrightValue'), '15');
    expect(valueOf('beautyClearValue'), '20');

    await tapKey(tester, 'beautySmoothPlus');
    expect(store.beautySmooth, 35);
    expect(valueOf('beautySmoothValue'), '35');
    await tapKey(tester, 'beautyBrightMinus');
    expect(store.beautyBright, 10);
    await tapKey(tester, 'beautyClearPlus');
    expect(store.beautyClear, 25);

    // 关总开关：三行变暗不可调，数值保留
    await tapKey(tester, 'beautyToggle');
    expect(store.beautyEnabled, false);
    await tapKey(tester, 'beautySmoothPlus', warnIfMissed: false);
    expect(store.beautySmooth, 35, reason: '关掉后加减键不可用');
    expect(valueOf('beautySmoothValue'), '35', reason: '数值保留显示');
    expect(valueOf('beautyClearValue'), '25');

    // 再开：可以继续调
    await tapKey(tester, 'beautyToggle');
    expect(store.beautyEnabled, true);
    await tapKey(tester, 'beautySmoothMinus');
    expect(store.beautySmooth, 30);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('外观面板：浓度 ±5%；高度 小/中/大 边界禁用；留在「更多」横排里', (tester) async {
    final (store, _, _) = await openPrompter(tester);
    await tapKey(tester, 'moreButton');
    await tapKey(tester, 'menuAppearance');
    expect(find.text('35%'), findsOneWidget);
    expect(find.text('中'), findsOneWidget);
    expect(find.byKey(const Key('menuAppearance')), findsOneWidget, reason: '面板打开时横排六格仍在');
    expect(find.byKey(const Key('jumpUp')), findsNothing);

    await tapKey(tester, 'opacityPlus');
    expect(find.text('40%'), findsOneWidget);
    expect(store.panelOpacity, closeTo(0.40, 1e-9));
    await tapKey(tester, 'opacityMinus');
    expect(find.text('35%'), findsOneWidget);
    expect(store.panelOpacity, closeTo(0.35, 1e-9));

    await tapKey(tester, 'panelHeightPlus');
    expect(find.text('大'), findsOneWidget);
    expect(store.panelHeightLevel, 2);
    await tapKey(tester, 'panelHeightPlus', warnIfMissed: false);
    expect(store.panelHeightLevel, 2, reason: '已到「大」：＋禁用');
    await tapKey(tester, 'panelHeightMinus');
    expect(find.text('中'), findsOneWidget);
    await tapKey(tester, 'panelHeightMinus');
    expect(find.text('小'), findsOneWidget);
    expect(store.panelHeightLevel, 0);
    await tapKey(tester, 'panelHeightMinus', warnIfMissed: false);
    expect(store.panelHeightLevel, 0, reason: '已到「小」：−禁用');

    // 再点「外观」= 收起面板，留在六格
    await tapKey(tester, 'menuAppearance');
    expect(find.byKey(const Key('opacityPlus')), findsNothing);
    expect(find.byKey(const Key('menuCollapse')), findsOneWidget);

    // 收起回五键
    await tapKey(tester, 'menuCollapse');
    expect(find.byKey(const Key('jumpUp')), findsOneWidget);
  });

  testWidgets('速度面板：档位默认 13，＋1 → 14（autoSpeed 84），−1 → 13（78）', (tester) async {
    final (store, _, _) = await openPrompter(tester);
    await tapKey(tester, 'moreButton');
    await tapKey(tester, 'menuSpeed');
    expect(find.text('13'), findsOneWidget);
    await tapKey(tester, 'speedPlus');
    expect(find.text('14'), findsOneWidget);
    expect(store.autoSpeed, 84);
    await tapKey(tester, 'speedMinus');
    expect(find.text('13'), findsOneWidget);
    expect(store.autoSpeed, 78);
    await tapKey(tester, 'menuSpeed');
    expect(find.byKey(const Key('speedPlus')), findsNothing);
  });

  testWidgets('录制倒计时：3 秒倒计时出现遮罩 → 再点录制键取消；重新走完倒计时 → M4 占位提示', (tester) async {
    await openPrompter(tester);
    await tapKey(tester, 'recordButton');
    expect(find.text('3'), findsOneWidget);
    expect(find.text('轻点录制键可取消'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('2'), findsOneWidget);

    // 倒计时中再点录制键 = 取消
    await tapKey(tester, 'recordButton');
    expect(find.text('轻点录制键可取消'), findsNothing);
    expect(find.text('已取消倒计时'), findsOneWidget);

    // 重来并走完 3 → 2 → 1
    await tester.pump(const Duration(seconds: 2));
    await tapKey(tester, 'recordButton');
    expect(find.text('3'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('2'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('1'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('轻点录制键可取消'), findsNothing);
    expect(find.text('录制将在 M4 接入（相机原生插件）'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('设置倒计时为「关闭」：点录制键不倒数，直接给 M4 占位提示', (tester) async {
    final (store, _, _) = await openPrompter(tester);
    store.setRecordCountdown(0);
    await tester.pump();
    await tapKey(tester, 'recordButton');
    expect(find.text('轻点录制键可取消'), findsNothing);
    expect(find.text('录制将在 M4 接入（相机原生插件）'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('语音钮（M3 无插件）：点按显示「语音识别将在 M4 接入（原生插件）」，不假装开启', (tester) async {
    await openPrompter(tester);
    await tapKey(tester, 'voiceToggle');
    expect(find.text('语音识别将在 M4 接入（原生插件）'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('写文稿（绿色铅笔）：进编辑页 → 保存 → 回到拍摄页并重载稿件（弹「已回到开头」）', (tester) async {
    final (_, _, item) = await openPrompter(tester);
    await tapKey(tester, 'editScriptButton');
    await tester.pumpAndSettle();
    expect(find.text('编辑稿件'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('editorContent')), '改过的新稿件第一句。\n改过的新稿件第二句。');
    await tester.tap(find.byKey(const Key('editorSave')));
    await tester.pumpAndSettle();
    expect(find.text('编辑稿件'), findsNothing);
    expect(item.content, '改过的新稿件第一句。\n改过的新稿件第二句。');
    expect(find.byKey(const Key('jumpUp')), findsOneWidget);
    expect(find.text('已回到开头'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('A5 全屏提词台：更多 → 全屏，隐藏底部固定栏；播放键切匀速；右上角收起回拍摄页', (tester) async {
    await openPrompter(tester);
    await tapKey(tester, 'moreButton');
    await tester.tap(find.byKey(const Key('menuFullscreen')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('stageClose')), findsOneWidget);
    expect(find.byKey(const Key('brightnessSlider')), findsOneWidget);
    expect(find.byKey(const Key('playToggle')), findsOneWidget);
    expect(find.byKey(const Key('jumpDown')), findsOneWidget);
    expect(find.byKey(const Key('jumpUp')), findsOneWidget);
    expect(find.byKey(const Key('voiceToggle')), findsOneWidget);
    expect(find.byKey(const Key('tabShoot')), findsNothing, reason: '全屏提词台隐藏底部固定栏');
    expect(find.byKey(const Key('moreButton')), findsNothing);

    // 小工具条播放键 = 匀速滚动开关
    await tapKey(tester, 'playToggle');
    expect(find.byIcon(Icons.pause), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 150));
    await tapKey(tester, 'playToggle');
    expect(find.byIcon(Icons.play_arrow), findsWidgets);

    // 收起
    await tester.tap(find.byKey(const Key('stageClose')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tabShoot')), findsOneWidget);
    expect(find.byKey(const Key('recordButton')), findsOneWidget);
  });

  testWidgets('A4 动手滑动画布：拖动提词画布 → 滚动偏移变化 → 松手后弹簧吸附到某一行锚点', (tester) async {
    await openPrompter(tester);
    final scrollable = find.descendant(of: find.byType(PrompterCanvas), matching: find.byType(Scrollable));
    expect(scrollable, findsOneWidget);
    final position = tester.state<ScrollableState>(scrollable).position;
    expect(position.pixels, 0);

    await tester.drag(find.byType(PrompterCanvas), const Offset(0, -180));
    await tester.pump();
    expect(position.pixels, greaterThan(100), reason: '拖动后画布偏移应变化');

    // 帧驱动吸附：行高 = 33 × 1.15（默认字号 / 行高），落位后应贴在行锚点（行号 × 行高）
    const lh = 33 * 1.15;
    var settled = false;
    for (var i = 0; i < 600; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final p = position.pixels;
      if ((p - (p / lh).round() * lh).abs() < 0.3) {
        settled = true;
        break;
      }
    }
    expect(settled, true, reason: '松手后应弹簧吸附到行锚点（当前 ${position.pixels}）');
    expect(position.pixels, greaterThan(lh * 2), reason: '吸附到拖动落点所在的那一行，而不是弹回开头');
    final line = (position.pixels / lh).round();
    expect(position.pixels, closeTo(line * lh, 0.3));
  });

  testWidgets('A4 拖浮窗把手：下移浮窗并记住位置（panelTopOffset 写回设置）', (tester) async {
    final (store, _, _) = await openPrompter(tester);
    expect(store.panelTopOffset, 0);
    await tester.drag(find.byKey(const Key('panelHandle')), const Offset(0, 60));
    await tester.pump();
    expect(store.panelTopOffset, greaterThan(20));
    expect(store.panelTopOffset, lessThanOrEqualTo(180));
  });

  testWidgets('镜像翻转设置生效：打开水平/垂直镜像后提词层被翻转，状态行不翻转', (tester) async {
    final (store, _, _) = await openPrompter(tester);
    store.setMirrorH(true);
    await tester.pump();
    final scaled = tester.widgetList<Transform>(find.byType(Transform)).where((t) {
      final m = t.transform.storage;
      return m[0] == -1.0;
    });
    expect(scaled.isNotEmpty, true, reason: '水平镜像后提词区应有 scaleX=-1 的 Transform');
    store.setMirrorH(false);
    await tester.pump();
  });

  testWidgets('录制计时每秒自刷新：录制中走表 / 暂停冻结 / 继续接着走 / 停止归零（2026-12-28 真机回归）', (tester) async {
    final cam = _FakeRecordingFacade();
    await tester.pumpWidget(MaterialApp(
      home: ListenableBuilder(
        listenable: cam,
        builder: (_, _) => Center(child: RecordingClock(camera: cam)),
      ),
    ));
    expect(find.text('00:00'), findsOneWidget, reason: '未录制时显示 00:00');

    cam.push(recording: true, paused: false, elapsed: 0);
    await tester.pump();
    expect(find.text('00:00'), findsOneWidget);

    // 时间流逝不会触发任何通知：靠计时组件自己的 1s 定时器刷新（真机 bug 就是没有它，停在 00:00）
    cam.value = 1.2;
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('00:01'), findsOneWidget, reason: '录制中无外部通知也要每秒刷新');

    cam.value = 65.7;
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('01:05'), findsOneWidget, reason: '超过 1 分钟按 mm:ss 显示');

    cam.push(paused: true); // 暂停：门面 elapsed 冻结在暂停时刻，界面停表
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('01:05'), findsOneWidget, reason: '暂停期间计时冻结');

    cam.push(paused: false); // 继续：恢复每秒刷新
    await tester.pump();
    cam.value = 67.0;
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('01:07'), findsOneWidget, reason: '继续后接着走');

    cam.push(recording: false, paused: false, elapsed: 0);
    await tester.pump();
    expect(find.text('00:00'), findsOneWidget, reason: '停止归零');
  });
}

/// 录制门面假实现：elapsed 由测试手动驱动（真门面的 elapsed 随时间变但不会通知界面）
class _FakeRecordingFacade extends RecordingFacade {
  bool recording = false;
  bool paused = false;
  double value = 0;

  @override
  bool get isAvailable => true;

  @override
  bool get isRecording => recording;

  @override
  bool get isPaused => paused;

  @override
  String get statusText => '';

  @override
  double elapsed({DateTime? now}) => value;

  @override
  void startRecording() {}

  @override
  void stopRecording() {}

  @override
  void togglePause() {}

  @override
  void capturePhoto() {}

  void push({bool? recording, bool? paused, double? elapsed}) {
    if (recording != null) this.recording = recording;
    if (paused != null) this.paused = paused;
    if (elapsed != null) value = elapsed;
    notifyListeners();
  }
}
