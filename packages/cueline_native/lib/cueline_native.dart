/// CueLine 原生媒体插件（M4）的 Dart 侧客户端。
///
/// 只做通道封装，不含业务状态机：
/// - 相机/录制/拍照/美颜：MethodChannel `cueline/camera` + EventChannel `cueline/camera_events`
/// - 语音识别：MethodChannel `cueline/speech` + EventChannel `cueline/speech_events`
/// - 屏幕亮度（全屏提词台）：MethodChannel `cueline/display`
/// - 相机预览：PlatformView `cueline/camera_preview`
///
/// iOS 复用参照版 Swift（CameraManager / BeautyCaptureEngine / SFSpeechBackend）；
/// Android 为 Kotlin 实现（CameraX + 语音识别），通道名与事件格式与 iOS 完全一致。
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart' show PlatformViewHitTestBehavior;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// 原生能力探测结果（`cueline/camera` 的 `ping`）。
class NativeCapabilities {
  const NativeCapabilities({
    required this.platform,
    required this.camera,
    required this.speech,
  });

  /// `ios` / `android`
  final String platform;
  final bool camera;
  final bool speech;
}

/// 相机状态快照（`cueline/camera` 的返回值，也是 `camera_events` 里 `state` 事件的字段）。
class NativeCameraState {
  const NativeCameraState({
    this.isRecording = false,
    this.isPaused = false,
    this.statusText = '',
  });

  final bool isRecording;
  final bool isPaused;
  final String statusText;

  factory NativeCameraState.fromMap(Map<Object?, Object?> map) {
    return NativeCameraState(
      isRecording: map['isRecording'] == true,
      isPaused: map['isPaused'] == true,
      statusText: (map['statusText'] as String?) ?? '',
    );
  }
}

/// 通道封装：可注入自定义通道便于单测。
class CueLineNative {
  CueLineNative({
    MethodChannel? cameraChannel,
    EventChannel? cameraEvents,
    MethodChannel? speechChannel,
    EventChannel? speechEvents,
    MethodChannel? displayChannel,
  }) : cameraChannel = cameraChannel ?? const MethodChannel('cueline/camera'),
       cameraEvents = cameraEvents ?? const EventChannel('cueline/camera_events'),
       speechChannel = speechChannel ?? const MethodChannel('cueline/speech'),
       speechEvents = speechEvents ?? const EventChannel('cueline/speech_events'),
       displayChannel = displayChannel ?? const MethodChannel('cueline/display');

  static final CueLineNative instance = CueLineNative();

  final MethodChannel cameraChannel;
  final EventChannel cameraEvents;
  final MethodChannel speechChannel;
  final EventChannel speechEvents;
  final MethodChannel displayChannel;

  /// 探测原生插件是否注册（无插件 / 单测环境返回 null）。
  Future<NativeCapabilities?> probe() async {
    try {
      final map = await cameraChannel.invokeMapMethod<String, Object?>('ping');
      if (map == null) return null;
      return NativeCapabilities(
        platform: (map['platform'] as String?) ?? 'unknown',
        camera: map['camera'] == true,
        speech: map['speech'] == true,
      );
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<NativeCameraState> getCameraState() async {
    final map = await cameraChannel.invokeMapMethod<String, Object?>('getState');
    return NativeCameraState.fromMap(map ?? const {});
  }

  Future<void> setBrightness(double value) async {
    try {
      await displayChannel.invokeMethod<void>('setBrightness', value);
    } on MissingPluginException {
      // 无插件环境（单测 / 桌面）忽略
    } on PlatformException {
      // 亮度设置失败不影响提词
    }
  }

  Future<double?> getBrightness() async {
    try {
      final value = await displayChannel.invokeMethod<num>('getBrightness');
      return value?.toDouble();
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}

/// 相机预览平台视图（iOS `AVSampleBufferDisplayLayer` / Android CameraX PreviewView 经 Texture 合成）。
///
/// 与参照版一致：前置摄像头画面按水平镜像显示（只翻显示层，录制/拍照的像素不翻）。
class CueLineCameraPreview extends StatelessWidget {
  const CueLineCameraPreview({super.key});

  static const String viewType = 'cueline/camera_preview';

  @override
  Widget build(BuildContext context) {
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      return UiKitView(
        viewType: viewType,
        hitTestBehavior: PlatformViewHitTestBehavior.transparent,
      );
    }
    if (defaultTargetPlatform == TargetPlatform.android) {
      return AndroidView(
        viewType: viewType,
        layoutDirection: TextDirection.ltr,
        creationParams: const <String, dynamic>{},
        creationParamsCodec: const StandardMessageCodec(),
      );
    }
    return const ColoredBox(color: Color(0xFF000000));
  }
}
