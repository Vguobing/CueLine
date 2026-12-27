import 'dart:async';

import 'package:cueline_native/cueline_native.dart';
import 'package:flutter/foundation.dart';

import 'native_recording_facade.dart';
import 'native_speech_driver.dart';
import 'recording_facade.dart';
import 'speech_driver.dart';

/// 原生插件 `cueline_native` 能力探测结果的进程级缓存。
///
/// main() 启动时调用 [probe]：
/// - 有原生插件 → 相机 / 语音 / 亮度走原生实现；
/// - 无插件（单测、桌面、插件未注册）→ 回退 M3 占位实现与提示文案。
class NativeBridge {
  NativeBridge._();

  static NativeCapabilities? capabilities;

  /// 原生插件已注册（任一能力可用即视为可用）
  static bool get available => capabilities != null;

  static bool get cameraAvailable => capabilities?.camera == true;

  static bool get speechAvailable => capabilities?.speech == true;

  /// 启动时探测（无插件时 capabilities 保持 null，不抛异常）
  static Future<void> probe({CueLineNative? native}) async {
    capabilities = await (native ?? CueLineNative.instance).probe();
    if (kDebugMode) {
      final c = capabilities;
      debugPrint(
        '[CueLine] native probe: '
        '${c == null ? 'none' : '${c.platform} camera=${c.camera} speech=${c.speech}'}',
      );
    }
  }

  /// 页面层取相机门面：原生可用 → [NativeRecordingFacade]；否则 M3 占位
  static RecordingFacade createRecordingFacade() =>
      cameraAvailable ? NativeRecordingFacade() : PlaceholderRecordingFacade();

  /// VM 取语音驱动工厂：原生可用 → [NativeSpeechDriver]；否则 null（VM 给 M4 提示）
  static SpeechDriverFactory? get speechFactory => speechAvailable
      ? ({List<String> contextualStrings = const []}) =>
            NativeSpeechDriver(contextualStrings: contextualStrings)
      : null;
}
