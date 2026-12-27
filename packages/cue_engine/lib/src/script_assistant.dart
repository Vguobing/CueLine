import 'follow_engine.dart' show generateUuidV4;

// AI 能力端口（移植自 `CueCore/ScriptAssistant.swift`）
// 约定：引擎纯逻辑、零网络 / 零 UI 依赖；界面只认识这里的接口与结果模型，
// 以后插「端侧基础模型」「云端大模型」实现时，界面一行不改。

/// 助手能做的事（能力标签）
enum AssistantCapability {
  /// 润色（口语化、去书面腔、长短句、断句气口）
  polish,

  /// 违规词 / 敏感词检测
  complianceCheck,

  /// 标点断句（按气口自动分行）
  autoSegment,

  /// 起标题
  titleSuggest,
}

/// 建议的严重程度（违规词检测用）
enum AssistSeverity {
  info,
  warning,
  blocker,
}

/// 原文区间（UTF-16 偏移，`[start, end)`）
typedef TextRange = ({int start, int end});

/// 一次助手请求：做什么 + 针对哪段文本 + 可选的键值参数
class AssistRequest {
  AssistantCapability capability;
  String text;
  Map<String, String> options;

  AssistRequest({
    required this.capability,
    required this.text,
    Map<String, String>? options,
  }) : options = options ?? <String, String>{};
}

/// 助手给出的一条建议（采纳与否由界面/用户决定）
class AssistSuggestion {
  final String id;

  /// 针对原文哪一段（UTF-16 偏移）；null 表示针对整篇（如起标题）
  final TextRange? originalRange;

  /// 建议改成什么
  final String replacement;

  /// 为什么（给用户看的一句话）
  final String note;

  /// 严重程度
  final AssistSeverity severity;

  AssistSuggestion({
    String? id,
    this.originalRange,
    required this.replacement,
    required this.note,
    this.severity = AssistSeverity.info,
  }) : id = id ?? generateUuidV4();

  @override
  bool operator ==(Object other) =>
      other is AssistSuggestion &&
      other.id == id &&
      other.originalRange == originalRange &&
      other.replacement == replacement &&
      other.note == note &&
      other.severity == severity;

  @override
  int get hashCode => Object.hash(id, originalRange, replacement, note, severity);

  @override
  String toString() => 'AssistSuggestion($replacement, $note, ${severity.name})';
}

/// AI 能力端口：所有助手实现（规则 / 端侧模型 / 云端模型）共用同一接口。
abstract interface class ScriptAssistant {
  String get id;
  String get displayName;
  bool get requiresNetwork;
  bool get requiresUserConsent;
  Set<AssistantCapability> get capabilities;
  Future<List<AssistSuggestion>> suggest(AssistRequest request);
}

/// 本地规则助手骨架：零成本、可离线、可单测。
/// 当前 `suggest` 一律返回空数组（AI 1.0 再填违规词词典与标点断句规则）。
class RuleBasedAssistant implements ScriptAssistant {
  const RuleBasedAssistant();

  @override
  String get id => 'rules';

  @override
  String get displayName => '本地规则';

  @override
  bool get requiresNetwork => false;

  @override
  bool get requiresUserConsent => false;

  @override
  Set<AssistantCapability> get capabilities =>
      {AssistantCapability.autoSegment, AssistantCapability.complianceCheck};

  @override
  Future<List<AssistSuggestion>> suggest(AssistRequest request) async {
    return const [];
  }
}
