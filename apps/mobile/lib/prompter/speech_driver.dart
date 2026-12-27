/// 语音识别驱动接口（M4：由原生插件 `cueline_native` 实现——iOS SFSpeechRecognizer 端侧 /
/// Android 端侧识别；M3 测试用假驱动）。
/// 与 iOS `SpeechBackend` 的回调口径一致：累积转写 / 音量峰值 / 就绪 / 出错 / 自然结束。
abstract class SpeechDriver {
  /// 启动识别（异步：权限 → 音频会话 → 识别后端）。
  ///
  /// 返回 true = 启动流程已受理，就绪或失败由 [onReady] / [onError] 回调落定；
  /// 返回 false = 同步就绪失败（等于一次启动失败，调用方走 auto-reconnect / 失败计数）。
  bool start({
    required void Function(String cumulative) onCumulative,
    required void Function(double peak) onLevel,
    required void Function() onReady,
    required void Function(String message) onError,
    required void Function() onFinal,
  });

  void stop();
}

/// 启动驱动；[contextualStrings] 是稿件词表（提升专有名词识别率，可为空）。
typedef SpeechDriverFactory = SpeechDriver Function({List<String> contextualStrings});
