import 'dart:async';
import 'dart:math' as math;

import 'package:cueline_native/cueline_native.dart';
import 'package:flutter/services.dart';

import 'recording_facade.dart';

/// 原生相机 / 录制 / 拍照 / 美颜门面（M4）：经 `cueline_native` 的 `cueline/camera` 通道
/// 驱动 iOS（参照版 CameraManager / BeautyCaptureEngine）或 Android（CameraX）。
///
/// 状态以原生事件流为准（`state` 事件 / 方法返回的 state 快照）；
/// 录制计时的暂停补偿在 Dart 侧按状态变化时刻累计（口径同 iOS `CameraManager.elapsed(now:)`）。
class NativeRecordingFacade extends RecordingFacade {
  NativeRecordingFacade({CueLineNative? native})
      : _native = native ?? CueLineNative.instance {
    _sub = _native.cameraEvents.receiveBroadcastStream().listen(
          _onEvent,
          onError: (Object _) {},
        );
  }

  final CueLineNative _native;
  StreamSubscription<dynamic>? _sub;

  bool _available = true;
  bool _isRecording = false;
  bool _isPaused = false;
  String _statusText = '';
  bool _disposed = false;

  DateTime? _recordingStart;
  DateTime? _pauseStart;
  Duration _pausedTotal = Duration.zero;

  @override
  bool get isAvailable => _available;

  @override
  bool get isRecording => _isRecording;

  @override
  bool get isPaused => _isPaused;

  @override
  String get statusText => _statusText;

  @override
  double elapsed({DateTime? now}) {
    final start = _recordingStart;
    if (start == null) return 0;
    final t = now ?? DateTime.now();
    var paused = _pausedTotal;
    final pauseStart = _pauseStart;
    if (pauseStart != null) {
      final d = t.difference(pauseStart);
      if (d > Duration.zero) paused += d;
    }
    final ms = t.difference(start).inMilliseconds - paused.inMilliseconds;
    return math.max(0, ms) / 1000.0;
  }

  /// 进入拍摄页：申请相机权限并启动预览（幂等）
  Future<void> activate() async {
    final state = await _invokeState('configure');
    if (state != null) _applyState(state);
  }

  /// 离开拍摄页 / 进入提词台 / 进编辑页：停预览省电（原生侧录制中不打断）
  Future<void> stop() async {
    final state = await _invokeState('stop');
    if (state != null) _applyState(state);
  }

  /// 返回拍摄页 / 退出提词台 / 编辑页关闭：恢复预览
  Future<void> resume() async {
    final state = await _invokeState('resume');
    if (state != null) _applyState(state);
  }

  /// 推送美颜参数（与设置存储同源）
  Future<void> setBeauty({
    required bool enabled,
    required int smooth,
    required int bright,
    required int clear,
  }) async {
    try {
      await _native.cameraChannel.invokeMethod<void>('setBeauty', <String, Object?>{
        'enabled': enabled,
        'smooth': smooth,
        'bright': bright,
        'clear': clear,
      });
    } on MissingPluginException {
      // 无插件环境忽略
    } on PlatformException {
      // 美颜设置失败不影响拍摄
    }
  }

  @override
  void startRecording() => _fire('startRecording');

  @override
  void stopRecording() => _fire('stopRecording');

  @override
  void togglePause() => _fire('togglePause');

  @override
  void capturePhoto() => _fire('capturePhoto');

  void _fire(String method) {
    _invokeState(method).then((state) {
      if (state != null) _applyState(state);
    });
  }

  Future<NativeCameraState?> _invokeState(String method) async {
    try {
      final map = await _native.cameraChannel
          .invokeMapMethod<String, Object?>(method, const <String, Object?>{});
      if (map == null) return null;
      // configure 返回 {granted, state:{...}}；其余方法直接返回 state 快照
      final raw = method == 'configure' ? map['state'] : map;
      if (raw is Map) return NativeCameraState.fromMap(raw);
      return null;
    } on MissingPluginException {
      _available = false;
      _notify();
      return null;
    } on PlatformException catch (e) {
      _setStatus('操作失败：${e.message ?? e.code}');
      return null;
    }
  }

  void _onEvent(dynamic event) {
    if (event is! Map) return;
    final type = event['type'];
    if (type == 'state') {
      _applyState(NativeCameraState.fromMap(event));
    } else if (type == 'photoSaved') {
      final ok = event['ok'] == true;
      if (!ok) {
        final err = event['error'];
        if (err is String && err.isNotEmpty) _setStatus(err);
      }
    }
  }

  void _applyState(NativeCameraState state) {
    final wasRecording = _isRecording;
    final wasPaused = _isPaused;
    final now = DateTime.now();
    if (state.isRecording && !wasRecording) {
      _recordingStart = now;
      _pausedTotal = Duration.zero;
      _pauseStart = state.isPaused ? now : null;
    } else if (!state.isRecording && wasRecording) {
      _recordingStart = null;
      _pauseStart = null;
      _pausedTotal = Duration.zero;
    } else if (state.isRecording) {
      if (state.isPaused && !wasPaused) {
        _pauseStart = now;
      } else if (!state.isPaused && wasPaused && _pauseStart != null) {
        _pausedTotal += now.difference(_pauseStart!);
        _pauseStart = null;
      }
    }
    _isRecording = state.isRecording;
    _isPaused = state.isPaused;
    _statusText = state.statusText;
    _notify();
  }

  void _setStatus(String text) {
    if (_statusText == text) return;
    _statusText = text;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _sub?.cancel();
    _sub = null;
    try {
      _native.cameraChannel.invokeMethod<void>('stop').catchError((Object _) {});
    } on MissingPluginException {
      // 无插件环境忽略
    } catch (_) {
      // 已分离的引擎：忽略
    }
    super.dispose();
  }
}
