import 'package:cue_engine/cue_engine.dart';

/// 稿件（对应 iOS `ScriptItem`；F-01 稿件管理：本地持久化）
/// 字段约定：新增字段一律带默认值（为以后云同步留好 revision / isArchived）。
class ScriptItem {
  ScriptItem({
    String? id,
    String title = '',
    this.content = '',
    DateTime? createdAt,
    DateTime? updatedAt,
    this.revision = 1,
    this.isArchived = false,
  })  : id = id ?? generateUuidV4(),
        title = title.isEmpty ? '未命名稿件' : title,
        createdAt = createdAt ?? DateTime.now(),
        updatedAt = updatedAt ?? DateTime.now();

  final String id;
  String title;
  String content;
  final DateTime createdAt;
  DateTime updatedAt;

  /// 修订号（以后云同步冲突判定用；初始 1）
  int revision;

  /// 软删除 / 回收站标记（默认 false）
  bool isArchived;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'content': content,
        'createdAt': createdAt.millisecondsSinceEpoch,
        'updatedAt': updatedAt.millisecondsSinceEpoch,
        'revision': revision,
        'isArchived': isArchived,
      };

  static ScriptItem fromJson(Map<String, dynamic> m) => ScriptItem(
        id: m['id'] as String?,
        title: (m['title'] as String?) ?? '',
        content: (m['content'] as String?) ?? '',
        createdAt: m['createdAt'] is num
            ? DateTime.fromMillisecondsSinceEpoch((m['createdAt'] as num).toInt())
            : null,
        updatedAt: m['updatedAt'] is num
            ? DateTime.fromMillisecondsSinceEpoch((m['updatedAt'] as num).toInt())
            : null,
        revision: (m['revision'] is num) ? (m['revision'] as num).toInt() : 1,
        isArchived: m['isArchived'] == true,
      );
}
