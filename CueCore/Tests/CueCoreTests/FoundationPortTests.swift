import XCTest
@testable import CueCore

/// 地基第一批（docs/地基-AI与上架.md §4.1 / §4.2）：AI 协议与权益端口。
final class FoundationPortTests: XCTestCase {

    // MARK: - RuleBasedAssistant

    func testRuleBasedAssistantMetadata() {
        let assistant = RuleBasedAssistant()
        XCTAssertEqual(assistant.id, "rules")
        XCTAssertEqual(assistant.displayName, "本地规则")
        XCTAssertFalse(assistant.requiresNetwork)
        XCTAssertFalse(assistant.requiresUserConsent)
        XCTAssertTrue(assistant.capabilities.contains(.autoSegment))
        XCTAssertTrue(assistant.capabilities.contains(.complianceCheck))
        XCTAssertEqual(assistant.capabilities.count, 2, "骨架阶段只声明本地规则能做的两项")
    }

    func testRuleBasedAssistantSuggestReturnsEmpty() async throws {
        let assistant = RuleBasedAssistant()
        let requests: [AssistRequest] = [
            AssistRequest(capability: .autoSegment, text: "今天我们来聊一聊提词器，这个东西到底好不好用"),
            AssistRequest(capability: .complianceCheck, text: "全网第一，国家级品质"),
            AssistRequest(capability: .polish, text: "本文旨在探讨", options: ["tone": "oral"]),
        ]
        for request in requests {
            let suggestions = try await assistant.suggest(request)
            XCTAssertTrue(suggestions.isEmpty, "骨架阶段 suggest 一律返回空数组（\(request.capability)）")
        }
    }

    /// 通过协议类型调用（界面只认识协议）
    func testRuleBasedAssistantUsableThroughProtocol() async throws {
        let assistant: any ScriptAssistant = RuleBasedAssistant()
        let result = try await assistant.suggest(AssistRequest(capability: .autoSegment, text: "测试"))
        XCTAssertEqual(result, [])
    }

    // MARK: - FreeAllEntitlements

    func testFreeAllEntitlementsUnlocksEveryFeature() {
        let entitlements: any EntitlementProvider = FreeAllEntitlements()
        XCTAssertTrue(entitlements.isPro)
        for feature in ProFeature.allCases {
            XCTAssertTrue(entitlements.isUnlocked(feature), "开发期 \(feature.rawValue) 应全部解锁")
        }
        XCTAssertEqual(ProFeature.allCases.count, 6)
    }

    // MARK: - 模型构造

    func testAssistRequestConstruction() {
        let minimal = AssistRequest(capability: .polish, text: "原文")
        XCTAssertEqual(minimal.capability, .polish)
        XCTAssertEqual(minimal.text, "原文")
        XCTAssertTrue(minimal.options.isEmpty, "options 默认空字典")

        let withOptions = AssistRequest(capability: .titleSuggest, text: "原文", options: ["maxLength": "20"])
        XCTAssertEqual(withOptions.options["maxLength"], "20")

        // 可变字段（界面可先构造再微调）
        var mutable = minimal
        mutable.text = "改过的原文"
        XCTAssertEqual(mutable.text, "改过的原文")
    }

    func testAssistSuggestionConstruction() {
        let suggestion = AssistSuggestion(
            originalRange: 0..<4,
            replacement: "大家好",
            note: "更口语化",
            severity: .warning
        )
        XCTAssertFalse(suggestion.id.uuidString.isEmpty)
        XCTAssertEqual(suggestion.originalRange, 0..<4)
        XCTAssertEqual(suggestion.replacement, "大家好")
        XCTAssertEqual(suggestion.note, "更口语化")
        XCTAssertEqual(suggestion.severity, .warning)

        // 默认值：severity = .info，originalRange 可为 nil（针对整篇）
        let wholeDocument = AssistSuggestion(originalRange: nil, replacement: "标题", note: "起标题")
        XCTAssertEqual(wholeDocument.severity, .info)
        XCTAssertNil(wholeDocument.originalRange)

        // 显式 id + Equatable
        let fixedID = UUID()
        let a = AssistSuggestion(id: fixedID, originalRange: nil, replacement: "x", note: "n")
        let b = AssistSuggestion(id: fixedID, originalRange: nil, replacement: "x", note: "n")
        XCTAssertEqual(a, b)

        // Identifiable：id 稳定
        XCTAssertEqual(a.id, fixedID)
    }

    func testAssistEnumsCoverage() {
        XCTAssertEqual(AssistantCapability.allCases, [.polish, .complianceCheck, .autoSegment, .titleSuggest])
        XCTAssertEqual(AssistSeverity.info.rawValue, "info")
        XCTAssertEqual(AssistSeverity.warning.rawValue, "warning")
        XCTAssertEqual(AssistSeverity.blocker.rawValue, "blocker")
    }
}
