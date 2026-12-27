import 'dart:async';

import 'package:cueline_native/cueline_native.dart';
import 'package:flutter/services.dart';

import 'speech_driver.dart';

/// 原生语音识别驱动（M4）：经 `cueline_native` 的 `cueline/speech` + `cueline/speech_events` 通道
/// 驱动 iOS SFSpeechRecognizer 端侧识别 / Android 端侧识别。
///
/// 事件口径与 iOS `SpeechBackend` 一致：
/// ready（音频 tap 就绪）/ cumulative（累积转写）/ level（音量峰值）/ error / final（自然结束）。
/// `start` 方法返回 `denied` 时回调 `onError('permission-denied')`，由 VM 停手并提示去系统设置。
class NativeSpeechDriver implements SpeechDriver {
  NativeSpeechDriver({CueLineNative? native, this.contextualStrings = const []})
      : _native = native ?? CueLineNative.instance;

  final CueLineNative _native;
  final List<String> contextualStrings;

  StreamSubscription<dynamic>? _sub;
  void Function(String)? _onCumulative;
  void Function(double)? _onLevel;
  void Function()? _onReady;
  void Function(String)? _onError;
  void Function()? _onFinal;
  bool _stopped = true;

  @override
  bool start({
    required void Function(String cumulative) onCumulative,
    required void Function(double peak) onLevel,
    required void Function() onReady,
    required void Function(String message) onError,
    required void Function() onFinal,
  }) {
    _onCumulative = onCumulative;
    _onLevel = onLevel;
    _onReady = onReady;
    _onError = onError;
    _onFinal = onFinal;
    _stopped = false;
    _sub?.cancel();
    _sub = _native.speechEvents.receiveBroadcastStream().listen(
          _onEvent,
          onError: (Object _) {
            if (!_stopped) _onError?.call('stream-error');
          },
        );
    _native.speechChannel
        .invokeMethod<String>('start', <String, Object?>{
      'locale': 'zh-CN',
      'contextualStrings': contextualStrings,
    }).then((status) {
      if (_stopped) return;
      switch (status) {
        case 'started':
          break; // 等 ready 事件落定就绪
        case 'denied':
          _onError?.call('permission-denied');
        case 'unavailable':
          _onError?.call('unavailable');
        default:
          _onError?.call('failed');
      }
    }).catchError((Object _) {
      if (!_stopped) _onError?.call('failed');
    });
    // 启动流程已受理（异步：权限 → 音频会话 → 识别后端，结果经事件流回调）
    return true;
  }

  void _onEvent(dynamic event) {
    if (_stopped || event is! Map) return;
    switch (event['type']) {
      case 'ready':
        _onReady?.call();
      case 'cumulative':
        final text = event['text'];
        if (text is String) _onCumulative?.call(text);
      case 'level':
        final v = event['value'];
        if (v is num) _onLevel?.call(v.toDouble());
      case 'error':
        _onError?.call((event['message'] as String?) ?? 'error');
      case 'final':
        _onFinal?.call();
    }
  }

  @override
  void stop() {
    _stopped = true;
    _sub?.cancel();
    _sub = null;
    _onCumulative = null;
    _onLevel = null;
    _onReady = null;
    _onError = null;
    _onFinal = null;
    try {
      _native.speechChannel.invokeMethod<void>('stop').catchError((Object _) {});
    } on MissingPluginException {
      // 无插件环境忽略
    } catch (_) {
      // 已分离的引擎：忽略
    }
  }
}
