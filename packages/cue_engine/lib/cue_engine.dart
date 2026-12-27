/// CueLine 跨平台核心引擎（CueCore 的纯 Dart 移植）。
///
/// 零 Flutter / 零平台依赖：可同时跑在 Flutter（iOS / Android）、Dart CLI（单测、对拍）里。
/// 每个模块都与 `CueCore/Sources/CueCore/*.swift` 一一对应，行为由 Swift↔Dart 对拍向量锁定
/// （见 `test/golden/`）。
library;

export 'src/beauty_tuning.dart';
export 'src/entitlements.dart';
export 'src/follow_engine.dart';
export 'src/follow_matcher.dart';
export 'src/phonetic_key.dart';
export 'src/script_assistant.dart';
export 'src/script_index.dart';
export 'src/scroll_physics.dart';
export 'src/smart_line_break.dart';
export 'src/text_normalizer.dart';
