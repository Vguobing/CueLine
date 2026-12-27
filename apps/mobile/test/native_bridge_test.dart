import 'package:cueline/prompter/native_bridge.dart';
import 'package:cueline/prompter/native_recording_facade.dart';
import 'package:cueline/prompter/native_speech_driver.dart';
import 'package:cueline/prompter/recording_facade.dart';
import 'package:cueline_native/cueline_native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// M4 原生插件 Dart 侧接线测试：用 flutter_test 的 mock method/stream handler
/// 模拟 `cueline_native` 的通道协议，验证门面 / 驱动的状态机与事件映射。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const cameraCh = MethodChannel('cueline/camera');
  const cameraEvents = EventChannel('cueline/camera_events');
  const speechCh = MethodChannel('cueline/speech');
  const speechEvents = EventChannel('cueline/speech_events');
  const displayCh = MethodChannel('cueline/display');

  MockStreamHandlerEventSink? cameraSink;
  MockStreamHandlerEventSink? speechSink;
  final speechCalls = <MethodCall>[];

  setUp(() {
    cameraSink = null;
    speechSink = null;
    speechCalls.clear();
    NativeBridge.capabilities = null;
    messenger.setMockStreamHandler(
      cameraEvents,
      MockStreamHandler.inline(onListen: (Object? args, MockStreamHandlerEventSink events) {
        cameraSink = events;
      }),
    );
    messenger.setMockStreamHandler(
      speechEvents,
      MockStreamHandler.inline(onListen: (Object? args, MockStreamHandlerEventSink events) {
        speechSink = events;
      }),
    );
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(cameraCh, null);
    messenger.setMockMethodCallHandler(speechCh, null);
    messenger.setMockMethodCallHandler(displayCh, null);
    messenger.setMockStreamHandler(cameraEvents, null);
    messenger.setMockStreamHandler(speechEvents, null);
    NativeBridge.capabilities = null;
  });

  test('probe：无插件返回 null（回退占位）；有插件解析能力并选出原生门面/驱动', () async {
    expect(await CueLineNative.instance.probe(), isNull);
    await NativeBridge.probe();
    expect(NativeBridge.available, false);
    expect(NativeBridge.createRecordingFacade(), isA<PlaceholderRecordingFacade>());
    expect(NativeBridge.speechFactory, isNull);

    messenger.setMockMethodCallHandler(cameraCh, (call) async {
      if (call.method == 'ping') return {'platform': 'ios', 'camera': true, 'speech': true};
      return null;
    });
    await NativeBridge.probe();
    expect(NativeBridge.available, true);
    expect(NativeBridge.cameraAvailable, true);
    expect(NativeBridge.speechAvailable, true);
    expect(NativeBridge.createRecordingFacade(), isA<NativeRecordingFacade>());
    expect(NativeBridge.speechFactory, isNotNull);
  });

  test('NativeRecordingFacade：configure / 录制 / 暂停计时补偿 / 停止 / 美颜下传', () async {
    final calls = <String>[];
    Object? beautyArgs;
    var rec = false;
    var paused = false;
    var status = '';
    messenger.setMockMethodCallHandler(cameraCh, (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'configure':
          return {
            'granted': true,
            'state': {'isRecording': rec, 'isPaused': paused, 'statusText': '相机不可用'},
          };
        case 'startRecording':
          rec = true;
          paused = false;
          break;
        case 'togglePause':
          paused = !paused;
          break;
        case 'stopRecording':
          rec = false;
          paused = false;
          status = '已保存到相册';
          break;
        case 'setBeauty':
          beautyArgs = call.arguments;
          break;
      }
      return {'isRecording': rec, 'isPaused': paused, 'statusText': status};
    });

    final facade = NativeRecordingFacade();
    addTearDown(facade.dispose);
    expect(facade.isAvailable, true);

    await facade.activate();
    expect(calls, contains('configure'));
    expect(facade.statusText, '相机不可用');
    expect(facade.isRecording, false);

    facade.setBeauty(enabled: true, smooth: 50, bright: 10, clear: 5);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(beautyArgs, {'enabled': true, 'smooth': 50, 'bright': 10, 'clear': 5});

    facade.startRecording();
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(facade.isRecording, true);
    expect(facade.isPaused, false);
    final e1 = facade.elapsed();
    expect(e1, greaterThan(0.03));

    // 暂停：计时冻结
    facade.togglePause();
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(facade.isPaused, true);
    final p1 = facade.elapsed();
    await Future<void>.delayed(const Duration(milliseconds: 120));
    final p2 = facade.elapsed();
    expect((p2 - p1).abs(), lessThan(0.02), reason: '暂停期间已录时长冻结');

    // 继续：暂停区间不计入
    facade.togglePause();
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(facade.isPaused, false);
    await Future<void>.delayed(const Duration(milliseconds: 110));
    final e3 = facade.elapsed();
    expect(e3 - p1, greaterThan(0.09), reason: '继续后从暂停时刻接着计');
    expect(e3 - p1, lessThan(0.3), reason: '120ms 暂停区间被扣除');

    // 停止：状态回到未录制，计时归零，状态文案来自原生
    facade.stopRecording();
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(facade.isRecording, false);
    expect(facade.statusText, '已保存到相册');
    expect(facade.elapsed(), 0);

    // 事件流：state 事件推送 + photoSaved 失败文案
    expect(cameraSink, isNotNull, reason: '门面构造时已订阅 camera_events');
    cameraSink!.success({
      'type': 'state',
      'isRecording': true,
      'isPaused': false,
      'statusText': '',
    });
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(facade.isRecording, true);
    expect(facade.elapsed(), greaterThan(0.0));

    cameraSink!.success({'type': 'photoSaved', 'ok': false, 'error': '相册权限被拒'});
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(facade.statusText, '相册权限被拒');

    // capturePhoto 透传
    facade.capturePhoto();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(calls, contains('capturePhoto'));
  });

  test('NativeSpeechDriver：start 参数（locale / 词表）→ 事件映射 ready/cumulative/level/error/final → stop', () async {
    messenger.setMockMethodCallHandler(speechCh, (call) async {
      speechCalls.add(call);
      if (call.method == 'start') return 'started';
      return null;
    });
    final driver = NativeSpeechDriver(contextualStrings: const ['cueline', '提词器']);
    final events = <String>[];
    final started = driver.start(
      onCumulative: (t) => events.add('cum:$t'),
      onLevel: (v) => events.add('level:$v'),
      onReady: () => events.add('ready'),
      onError: (m) => events.add('error:$m'),
      onFinal: () => events.add('final'),
    );
    expect(started, true, reason: '启动已受理，异步就绪');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(speechCalls.first.method, 'start');
    expect(speechCalls.first.arguments, {
      'locale': 'zh-CN',
      'contextualStrings': ['cueline', '提词器'],
    });
    expect(speechSink, isNotNull, reason: '驱动启动时已订阅 speech_events');

    speechSink!.success({'type': 'ready'});
    speechSink!.success({'type': 'cumulative', 'text': '大家好'});
    speechSink!.success({'type': 'level', 'value': 0.25});
    speechSink!.success({'type': 'error', 'message': 'kAFAssistantErrorDomain 1110'});
    speechSink!.success({'type': 'final'});
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(events, [
      'ready',
      'cum:大家好',
      'level:0.25',
      'error:kAFAssistantErrorDomain 1110',
      'final',
    ]);

    driver.stop();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(speechCalls.last.method, 'stop');
    // stop 后迟到事件被丢弃
    speechSink!.success({'type': 'cumulative', 'text': '不应再收到'});
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(events.length, 5);
  });

  test('NativeSpeechDriver：start 返回 denied → onError("permission-denied")；failed 映射', () async {
    var reply = 'denied';
    messenger.setMockMethodCallHandler(speechCh, (call) async {
      speechCalls.add(call);
      if (call.method == 'start') return reply;
      return null;
    });
    final errors = <String>[];
    NativeSpeechDriver().start(
      onCumulative: (_) {},
      onLevel: (_) {},
      onReady: () {},
      onError: errors.add,
      onFinal: () {},
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(errors, ['permission-denied']);

    reply = 'failed';
    NativeSpeechDriver().start(
      onCumulative: (_) {},
      onLevel: (_) {},
      onReady: () {},
      onError: errors.add,
      onFinal: () {},
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(errors, ['permission-denied', 'failed']);
  });

  test('CueLineNative 亮度通道：getBrightness / setBrightness；无插件时安全返回', () async {
    var value = 0.4;
    messenger.setMockMethodCallHandler(displayCh, (call) async {
      if (call.method == 'getBrightness') return value;
      if (call.method == 'setBrightness') {
        value = (call.arguments as num).toDouble();
        return null;
      }
      return null;
    });
    expect(await CueLineNative.instance.getBrightness(), 0.4);
    await CueLineNative.instance.setBrightness(0.8);
    expect(value, 0.8);
    messenger.setMockMethodCallHandler(displayCh, null);
    expect(await CueLineNative.instance.getBrightness(), isNull);
    await CueLineNative.instance.setBrightness(0.5); // 无插件不抛
  });
}
