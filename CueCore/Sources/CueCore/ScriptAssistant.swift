import Foundation

// AI 能力端口（docs/地基-AI与上架.md §4.1）
// 约定：CueCore 纯逻辑、零网络 / 零 UI 依赖；界面只认识这里的协议与结果模型，
// 以后插「端侧基础模型」「云端大模型」实现时，界面一行不改。

/// 助手能做的事（能力标签）
public enum AssistantCapability: String, Sendable, CaseIterable {
    /// 润色（口语化、去书面腔、长短句、断句气口）
    case polish
    /// 违规词 / 敏感词检测
    case complianceCheck
    /// 标点断句（按气口自动分行）
    case autoSegment
    /// 起标题
    case titleSuggest
}

/// 建议的严重程度（违规词检测用）
public enum AssistSeverity: String, Sendable {
    case info
    case warning
    case blocker
}

/// 一次助手请求：做什么 + 针对哪段文本 + 可选的键值参数（如语气、目标行宽）
public struct AssistRequest: Sendable {
    public var capability: AssistantCapability
    public var text: String
    public var options: [String: String]

    public init(capability: AssistantCapability, text: String, options: [String: String] = [:]) {
        self.capability = capability
        self.text = text
        self.options = options
    }
}

/// 助手给出的一条建议（界面只读这个结构；采纳与否由界面/用户决定）
public struct AssistSuggestion: Identifiable, Sendable, Equatable {
    public let id: UUID
    /// 针对原文哪一段（UTF-16 偏移，NSRange 口径）；nil 表示针对整篇（如起标题）
    public let originalRange: Range<Int>?
    /// 建议改成什么
    public let replacement: String
    /// 为什么（给用户看的一句话）
    public let note: String
    /// 严重程度（.info / .warning / .blocker）
    public let severity: AssistSeverity

    public init(
        id: UUID = UUID(),
        originalRange: Range<Int>?,
        replacement: String,
        note: String,
        severity: AssistSeverity = .info
    ) {
        self.id = id
        self.originalRange = originalRange
        self.replacement = replacement
        self.note = note
        self.severity = severity
    }
}

/// AI 能力端口：所有助手实现（规则 / 端侧模型 / 云端模型）共用同一协议。
public protocol ScriptAssistant: Sendable {
    var id: String { get }
    var displayName: String { get }
    var requiresNetwork: Bool { get }
    var requiresUserConsent: Bool { get }
    var capabilities: Set<AssistantCapability> { get }
    func suggest(_ request: AssistRequest) async throws -> [AssistSuggestion]
}

/// 本地规则助手骨架：零成本、可离线、可单测。
/// 接口先行：AI 1.0 再填本地违规词词典（complianceCheck）与标点断句规则（autoSegment），
/// 当前 `suggest` 一律返回空数组，不产生任何建议、不改任何界面行为。
public struct RuleBasedAssistant: ScriptAssistant {
    public init() {}

    public var id: String { "rules" }
    public var displayName: String { "本地规则" }
    public var requiresNetwork: Bool { false }
    public var requiresUserConsent: Bool { false }
    public var capabilities: Set<AssistantCapability> { [.autoSegment, .complianceCheck] }

    public func suggest(_ request: AssistRequest) async throws -> [AssistSuggestion] {
        // AI 1.0：按 request.capability 分别走违规词词典与标点断句规则。
        []
    }
}
