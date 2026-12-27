import 'package:material_ui/material_ui.dart';

/// 共享配色（对应 iOS 版 `PrompterPalette`）
class CueLineColors {
  /// QCam 式红（语音跟踪开 / 工具条激活键 / 对齐选中）
  static const Color accentRed = Color.fromARGB(255, 227, 79, 64); // 0.89, 0.31, 0.25

  /// 语音跟踪关闭时的米白底
  static const Color ivory = Color.fromARGB(255, 240, 235, 224); // 0.94, 0.92, 0.88

  /// 语音跟踪关闭态的米白灰（关 = 灰白，绿只给写文稿）
  static const Color voiceOff = Color.fromARGB(255, 219, 217, 209); // 0.86, 0.85, 0.82

  /// 美颜键 / 美颜面板的暖粉（#F58BB0）
  static const Color beautyPink = Color.fromRGBO(245, 139, 176, 1);

  /// 写文稿键的绿色（#2FA36B）
  static const Color editGreen = Color.fromRGBO(47, 163, 107, 1);

  /// 底栏未选中项
  static const Color tabIdle = Color.fromARGB(255, 139, 147, 160);

  /// 提词画布：米金锚点条 / 已读灰 / 未读白 / 阅读行黑
  static const Color anchorBar = Color.fromRGBO(217, 186, 140, 0.85);
  static const Color readText = Color.fromRGBO(168, 168, 168, 1);
  static const Color unreadText = Colors.white;
  static const Color cursorText = Colors.black;

  /// 文稿行尾「▶ 提词」文字色（1.0, 0.58, 0.53）
  static const Color promptLabel = Color.fromARGB(255, 255, 148, 135);

  /// 录音区「开始提词」渐变
  static const Color startPromptTop = Color.fromARGB(255, 255, 102, 87); // (1.0, 0.40, 0.34)
  static const Color startPromptBottom = Color.fromARGB(255, 230, 59, 46); // (0.90, 0.23, 0.18)
}

/// 底部固定栏与拍摄页工具栏共用的尺寸（对应 iOS `RootChrome`）
class RootChrome {
  static const double bottomBarHeight = 56;
  static const double dockGap = 7;
  static const double prompterDockHeight = 72;
  static const double prompterDockSideMargin = 10;
}

/// 屏幕安全区读取（对应 iOS `ScreenInsets`）
class ScreenInsets {
  static double top(BuildContext context, {double fallback = 44}) {
    final v = MediaQuery.viewPaddingOf(context).top;
    return v > 1 ? v : fallback;
  }

  static double bottom(BuildContext context, {double fallback = 34}) {
    final v = MediaQuery.viewPaddingOf(context).bottom;
    return v > 1 ? v : fallback;
  }
}
