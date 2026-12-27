import 'package:flutter/foundation.dart';

/// 相机 / 录制门面接口（M4 由 `cueline_native` 原生插件实现：
/// iOS 复用参照版 Swift 相机预览 + 录制暂停继续 + 拍照 + 美颜滤镜；Android CameraX + MediaCodec）。
/// 生命周期（activate / stop / resume）在实现类上提供，页面层用 `is NativeRecordingFacade` 判断。
abstract class RecordingFacade extends ChangeNotifier {
  bool get isAvailable;
  bool get isRecording;
  bool get isPaused;
  String get statusText;

  /// 已录时长（秒，扣除暂停区间）
  double elapsed({DateTime? now});

  void startRecording();
  void stopRecording();
  void togglePause();
  void capturePhoto();
}

/// M3 占位实现：没有相机；所有状态为「未录制」，操作不产生副作用（页面层会给提示）
class PlaceholderRecordingFacade extends RecordingFacade {
  @override
  bool get isAvailable => false;

  @override
  bool get isRecording => false;

  @override
  bool get isPaused => false;

  @override
  String get statusText => '';

  @override
  double elapsed({DateTime? now}) => 0;

  @override
  void startRecording() {}

  @override
  void stopRecording() {}

  @override
  void togglePause() {}

  @override
  void capturePhoto() {}
}
