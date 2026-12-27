/// 语音识别驱动接口（M3 只定义接口；M4 用 `cueline_speech` 原生插件实现：
/// iOS SFSpeechRecognizer / Android 端侧识别 PoC）。
/// 与 iOS `SpeechBackend` 的回调口径一致：累积转写 / 音量峰值 / 就绪 / 出错 / 自然结束。
abstract class SpeechDriver {
  /// 启动识别；返回 false = 无法启动（调用方走 handleError 自动重连逻辑）
  bool start({
    required void Function(String cumulative) onCumulative,
    required void Function(double peak) onLevel,
    required void Function() onReady,
    required void Function(String message) onError,
    required void Function() onFinal,
  });

  void stop();
}

typedef SpeechDriverFactory = SpeechDriver Function();
