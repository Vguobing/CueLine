import 'package:cue_engine/cue_engine.dart';
import 'package:test/test.dart';

/// 地基第一批（docs/地基-AI与上架.md §4.1 / §4.2）：AI 协议与权益端口
/// （移植自 CueCore/FoundationPortTests.swift）。
void main() {
  group('RuleBasedAssistant', () {
    test('testRuleBasedAssistantMetadata — 元信息', () {
      const assistant = RuleBasedAssistant();
      expect(assistant.id, 'rules');
      expect(assistant.displayName, '本地规则');
      expect(assistant.requiresNetwork, isFalse);
      expect(assistant.requiresUserConsent, isFalse);
      expect(assistant.capabilities, contains(AssistantCapability.autoSegment));
      expect(assistant.capabilities, contains(AssistantCapability.complianceCheck));
      expect(assistant.capabilities.length, 2, reason: '骨架阶段只声明本地规则能做的两项');
    });

    test('testRuleBasedAssistantSuggestReturnsEmpty — 骨架阶段 suggest 一律返回空数组', () async {
      const assistant = RuleBasedAssistant();
      final requests = [
        AssistRequest(capability: AssistantCapability.autoSegment, text: '今天我们来聊一聊提词器，这个东西到底好不好用'),
        AssistRequest(capability: AssistantCapability.complianceCheck, text: '全网第一，国家级品质'),
        AssistRequest(capability: AssistantCapability.polish, text: '本文旨在探讨', options: {'tone': 'oral'}),
      ];
      for (final request in requests) {
        final suggestions = await assistant.suggest(request);
        expect(suggestions, isEmpty, reason: '骨架阶段 suggest 一律返回空数组（${request.capability}）');
      }
    });

    test('testRuleBasedAssistantUsableThroughProtocol — 通过接口类型调用', () async {
      const ScriptAssistant assistant = RuleBasedAssistant();
      final result = await assistant.suggest(AssistRequest(capability: AssistantCapability.autoSegment, text: '测试'));
      expect(result, isEmpty);
    });
  });

  group('FreeAllEntitlements', () {
    test('testFreeAllEntitlementsUnlocksEveryFeature — 开发期全部解锁', () {
      const EntitlementProvider entitlements = FreeAllEntitlements();
      expect(entitlements.isPro, isTrue);
      for (final feature in ProFeature.values) {
        expect(entitlements.isUnlocked(feature), isTrue, reason: '开发期 ${feature.name} 应全部解锁');
      }
      expect(ProFeature.values.length, 6);
    });
  });

  group('模型构造', () {
    test('testAssistRequestConstruction — AssistRequest 构造', () {
      final minimal = AssistRequest(capability: AssistantCapability.polish, text: '原文');
      expect(minimal.capability, AssistantCapability.polish);
      expect(minimal.text, '原文');
      expect(minimal.options, isEmpty, reason: 'options 默认空字典');

      final withOptions = AssistRequest(
          capability: AssistantCapability.titleSuggest, text: '原文', options: {'maxLength': '20'});
      expect(withOptions.options['maxLength'], '20');

      // 可变字段（界面可先构造再微调）
      final mutable = minimal;
      mutable.text = '改过的原文';
      expect(mutable.text, '改过的原文');
    });

    test('testAssistSuggestionConstruction — AssistSuggestion 构造与相等性', () {
      final suggestion = AssistSuggestion(
        originalRange: (start: 0, end: 4),
        replacement: '大家好',
        note: '更口语化',
        severity: AssistSeverity.warning,
      );
      expect(suggestion.id.isNotEmpty, isTrue);
      expect(suggestion.originalRange, (start: 0, end: 4));
      expect(suggestion.replacement, '大家好');
      expect(suggestion.note, '更口语化');
      expect(suggestion.severity, AssistSeverity.warning);

      // 默认值：severity = info，originalRange 可为 null（针对整篇）
      final wholeDocument = AssistSuggestion(originalRange: null, replacement: '标题', note: '起标题');
      expect(wholeDocument.severity, AssistSeverity.info);
      expect(wholeDocument.originalRange, isNull);

      // 显式 id + Equatable
      const fixedID = '00000000-0000-4000-8000-000000000001';
      final a = AssistSuggestion(id: fixedID, originalRange: null, replacement: 'x', note: 'n');
      final b = AssistSuggestion(id: fixedID, originalRange: null, replacement: 'x', note: 'n');
      expect(a, b);

      // Identifiable：id 稳定
      expect(a.id, fixedID);
    });

    test('testAssistEnumsCoverage — 枚举覆盖', () {
      expect(AssistantCapability.values, [
        AssistantCapability.polish,
        AssistantCapability.complianceCheck,
        AssistantCapability.autoSegment,
        AssistantCapability.titleSuggest,
      ]);
      expect(AssistSeverity.info.name, 'info');
      expect(AssistSeverity.warning.name, 'warning');
      expect(AssistSeverity.blocker.name, 'blocker');
    });
  });
}
