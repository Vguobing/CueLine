import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/script_item.dart';
import 'sample_scripts.dart';

/// 文稿仓库（M3 存储选型）：本地 SharedPreferences 存 JSON（文稿量小；以后可换 SQLite / Drift，接口不变）。
/// 列表按 updatedAt 倒序（与 iOS `@Query(sort: updatedAt, order: .reverse)` 同口径）。
class ScriptRepository extends ChangeNotifier {
  ScriptRepository(this._prefs) {
    _load();
  }

  static const String _storageKey = 'cueline.scripts.v1';

  final SharedPreferences _prefs;
  final List<ScriptItem> _items = [];

  List<ScriptItem> get items => List.unmodifiable(_items);

  void _load() {
    _items.clear();
    final raw = _prefs.getString(_storageKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      for (final e in list) {
        if (e is Map<String, dynamic>) _items.add(ScriptItem.fromJson(e));
      }
    } catch (_) {
      // 坏数据不致命：当作空库，后续 seed 示例稿
    }
    _sort();
  }

  void _sort() {
    _items.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  }

  void _persist() {
    try {
      _prefs.setString(_storageKey, jsonEncode([for (final e in _items) e.toJson()]));
    } catch (_) {
      // 忽略编码失败
    }
  }

  /// 首次启动预置两篇示例稿
  void seedSamplesIfNeeded() {
    if (_items.isNotEmpty) return;
    var t = DateTime.now();
    for (final (title, content) in kSampleScripts) {
      _items.add(ScriptItem(title: title, content: content, updatedAt: t));
      t = t.subtract(const Duration(milliseconds: 1));
    }
    _sort();
    _persist();
    notifyListeners();
  }

  ScriptItem? byId(String id) {
    for (final e in _items) {
      if (e.id == id) return e;
    }
    return null;
  }

  /// 新建（空壳草稿或正式稿）
  ScriptItem add({String title = '', String content = ''}) {
    final item = ScriptItem(title: title, content: content);
    _items.add(item);
    _sort();
    _persist();
    notifyListeners();
    return item;
  }

  /// 保存编辑（更新时间 → 置顶；显式落盘）
  void save(ScriptItem item) {
    item.updatedAt = DateTime.now();
    _sort();
    _persist();
    notifyListeners();
  }

  void delete(ScriptItem item) {
    _items.removeWhere((e) => e.id == item.id);
    _persist();
    notifyListeners();
  }
}
