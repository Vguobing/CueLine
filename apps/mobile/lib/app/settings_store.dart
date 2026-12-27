import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 设置存储（对应 iOS 版 `@AppStorage` 键；键名 / 默认值沿用 17 键语义 + 3 个辅助键）。
/// 提词页、设置页、面板共用同一个实例；任一处改动 → notifyListeners → 提词编排器即时生效。
class SettingsStore extends ChangeNotifier {
  SettingsStore(this._prefs) {
    _migrate();
  }

  final SharedPreferences _prefs;

  // ---- 键名（与 iOS AppStorage 一致）----
  static const kFontSize = 'fontSize';
  static const kLineHeightRatio = 'lineHeightRatio';
  static const kTextMargin = 'textMargin';
  static const kTextAlign = 'textAlign';
  static const kAutoLineBreak = 'autoLineBreak';
  static const kFeatherFraction = 'featherFraction';
  static const kReadLineFraction = 'readLineFraction';
  static const kAutoSpeed = 'autoSpeed';
  static const kRecordCountdown = 'recordCountdown';
  static const kPanelHeightLevel = 'panelHeightLevel';
  static const kPanelTopOffset = 'panelTopOffset';
  static const kMirrorH = 'mirrorH';
  static const kMirrorV = 'mirrorV';
  static const kBeautyEnabled = 'beautyEnabled';
  static const kBeautySmooth = 'beautySmooth';
  static const kBeautyBright = 'beautyBright';
  static const kBeautyClear = 'beautyClear';
  static const kPanelOpacity = 'panelOpacity';
  static const kLastScriptID = 'lastScriptID';
  static const _kHeightMigration = 'panelHeightLevelDefaultMigrated048';

  /// `-resetSettings` 对应的 17 个键（不含 panelOpacity / lastScriptID；外观浓度属于用户偏好，测试不动它）
  static const List<String> resettableKeys = [
    kFontSize, kLineHeightRatio, kTextMargin, kTextAlign, kAutoLineBreak,
    kFeatherFraction, kReadLineFraction, kAutoSpeed, kRecordCountdown,
    kPanelHeightLevel, kPanelTopOffset, kMirrorH, kMirrorV,
    kBeautyEnabled, kBeautySmooth, kBeautyBright, kBeautyClear,
  ];

  double _d(String key, double fallback) {
    final v = _prefs.get(key);
    return v is num ? v.toDouble() : fallback;
  }

  int _i(String key, int fallback) {
    final v = _prefs.get(key);
    return v is num ? v.toInt() : fallback;
  }

  bool _b(String key, bool fallback) {
    final v = _prefs.get(key);
    return v is bool ? v : fallback;
  }

  /// 外观迁移（V0.0.047）：旧默认 80% / 中间默认 55% → 新默认 35%；用户手动调过的不动
  /// 比例迁移（V0.0.048）：panelHeightLevel 2（大）→ 1（中），一次性（带标记）
  void _migrate() {
    final op = _prefs.get(kPanelOpacity);
    if (op is num) {
      final v = op.toDouble();
      if ((v - 0.80).abs() < 0.001 || (v - 0.55).abs() < 0.001) {
        _prefs.setDouble(kPanelOpacity, 0.35);
      }
    }
    if (!_b(_kHeightMigration, false)) {
      if (_prefs.get(kPanelHeightLevel) == 2) {
        _prefs.setInt(kPanelHeightLevel, 1);
      }
      _prefs.setBool(_kHeightMigration, true);
    }
  }

  // ---- 读取（默认值与 iOS 统一：字号 33；锚点 0.56；柔缓 0.13；速度 78 = 档位 13；浓度 35%）----
  double get fontSize => _d(kFontSize, 33.0);
  double get lineHeightRatio => _d(kLineHeightRatio, 1.15);
  double get textMargin => _d(kTextMargin, 0.10);
  String get textAlign => _prefs.get(kTextAlign) is String
      ? _prefs.get(kTextAlign) as String
      : 'left';
  bool get autoLineBreak => _b(kAutoLineBreak, true);
  double get featherFraction => _d(kFeatherFraction, 0.13);
  double get readLineFraction => _d(kReadLineFraction, 0.56);
  double get autoSpeed => _d(kAutoSpeed, 78.0);
  int get recordCountdown => _i(kRecordCountdown, 3);
  int get panelHeightLevel => _i(kPanelHeightLevel, 1);
  double get panelTopOffset => _d(kPanelTopOffset, 0.0);
  bool get mirrorH => _b(kMirrorH, false);
  bool get mirrorV => _b(kMirrorV, false);
  bool get beautyEnabled => _b(kBeautyEnabled, true);
  int get beautySmooth => _i(kBeautySmooth, 30);
  int get beautyBright => _i(kBeautyBright, 15);
  int get beautyClear => _i(kBeautyClear, 20);
  double get panelOpacity => _d(kPanelOpacity, 0.35);
  String get lastScriptID => _prefs.get(kLastScriptID) is String
      ? _prefs.get(kLastScriptID) as String
      : '';

  // ---- 写入（值不变则不通知；通知后提词编排器按差异应用）----
  void _write(String key, Object value, Object? current) {
    if (current == value) return;
    if (value is double) {
      _prefs.setDouble(key, value);
    } else if (value is int) {
      _prefs.setInt(key, value);
    } else if (value is bool) {
      _prefs.setBool(key, value);
    } else {
      _prefs.setString(key, value.toString());
    }
    notifyListeners();
  }

  void setFontSize(double v) => _write(kFontSize, v, _prefs.get(kFontSize) is num ? _d(kFontSize, 33) : null);
  void setLineHeightRatio(double v) => _write(kLineHeightRatio, v, _prefs.get(kLineHeightRatio) is num ? _d(kLineHeightRatio, 1.15) : null);
  void setTextMargin(double v) => _write(kTextMargin, v, _prefs.get(kTextMargin) is num ? _d(kTextMargin, 0.10) : null);
  void setTextAlign(String v) => _write(kTextAlign, v, _prefs.get(kTextAlign));
  void setAutoLineBreak(bool v) => _write(kAutoLineBreak, v, _prefs.get(kAutoLineBreak) is bool ? _b(kAutoLineBreak, true) : null);
  void setFeatherFraction(double v) => _write(kFeatherFraction, v, _prefs.get(kFeatherFraction) is num ? _d(kFeatherFraction, 0.13) : null);
  void setReadLineFraction(double v) => _write(kReadLineFraction, v, _prefs.get(kReadLineFraction) is num ? _d(kReadLineFraction, 0.56) : null);
  void setAutoSpeed(double v) => _write(kAutoSpeed, v, _prefs.get(kAutoSpeed) is num ? _d(kAutoSpeed, 78) : null);
  void setRecordCountdown(int v) => _write(kRecordCountdown, v, _prefs.get(kRecordCountdown) is num ? _i(kRecordCountdown, 3) : null);
  void setPanelHeightLevel(int v) => _write(kPanelHeightLevel, v, _prefs.get(kPanelHeightLevel) is num ? _i(kPanelHeightLevel, 1) : null);
  void setPanelTopOffset(double v) => _write(kPanelTopOffset, v, _prefs.get(kPanelTopOffset) is num ? _d(kPanelTopOffset, 0) : null);
  void setMirrorH(bool v) => _write(kMirrorH, v, _prefs.get(kMirrorH) is bool ? _b(kMirrorH, false) : null);
  void setMirrorV(bool v) => _write(kMirrorV, v, _prefs.get(kMirrorV) is bool ? _b(kMirrorV, false) : null);
  void setBeautyEnabled(bool v) => _write(kBeautyEnabled, v, _prefs.get(kBeautyEnabled) is bool ? _b(kBeautyEnabled, true) : null);
  void setBeautySmooth(int v) => _write(kBeautySmooth, v, _prefs.get(kBeautySmooth) is num ? _i(kBeautySmooth, 30) : null);
  void setBeautyBright(int v) => _write(kBeautyBright, v, _prefs.get(kBeautyBright) is num ? _i(kBeautyBright, 15) : null);
  void setBeautyClear(int v) => _write(kBeautyClear, v, _prefs.get(kBeautyClear) is num ? _i(kBeautyClear, 20) : null);
  void setPanelOpacity(double v) => _write(kPanelOpacity, v, _prefs.get(kPanelOpacity) is num ? _d(kPanelOpacity, 0.35) : null);
  void setLastScriptID(String v) => _write(kLastScriptID, v, _prefs.get(kLastScriptID) is String ? _prefs.get(kLastScriptID) : '');

  /// 测试 / DEBUG 用：把 17 个设置键还原为默认值（与 iOS `-resetSettings` 同口径，不重置 panelOpacity）
  void resetSettingsForDebug() {
    for (final key in resettableKeys) {
      _prefs.remove(key);
    }
    notifyListeners();
  }
}
