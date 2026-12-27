import 'package:flutter/foundation.dart';

/// M3 截图验收 / 调试直达（仅 DEBUG 有效，release 恒为 null）。
///
/// 用法（iOS 模拟器，启动参数 `-key value` 会进入 NSUserDefaults 参数域，SharedPreferences 可读）：
/// ```
/// xcrun simctl launch booted com.cueline.cueline -cuelineShot beauty
/// ```
/// 场景值：`shoot` 拍摄页 / `beauty` 美颜面板 / `layout` 排版面板 / `appearance` 外观面板 /
/// `speed` 速度面板 / `tools` 更多六格 / `stage` 全屏提词台 / `library` 文稿页 /
/// `editor` 编辑页 / `settings` 设置页。
class DebugScenario {
  DebugScenario._();

  static String? value;

  static bool get active => kDebugMode && value != null;

  static bool isOn(String name) => kDebugMode && value == name;
}
