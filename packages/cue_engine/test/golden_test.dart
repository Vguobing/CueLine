import 'dart:convert';
import 'dart:io';

import 'package:cue_engine/cue_engine.dart';
import 'package:test/test.dart';

/// Swift↔Dart 对拍：读 `test/golden/cuecore_golden.json`（由 CueCore 的 Swift 实现生成，
/// 见 tool/golden_dump/main.swift），逐项比对 Dart 移植版的输出。
/// 任何一项不一致 = 移植行为与 iOS 原生版有偏差，必须修到全绿。
void main() {
  final golden = jsonDecode(
    File('test/golden/cuecore_golden.json').readAsStringSync(),
  ) as Map<String, dynamic>;

  test('golden 文件版本与生成器', () {
    expect(golden['version'], 1);
    expect(golden['generator'], contains('Swift CueCore'));
  });

  test('normalize — 20 组归一化输入输出一致', () {
    final cases = golden['normalize'] as List<dynamic>;
    expect(cases.length, 20);
    for (final c in cases) {
      final m = c as Map<String, dynamic>;
      expect(TextNormalizer.normalize(m['in'] as String), m['out'], reason: 'in=${m['in']}');
    }
  });

  test('pinyin — 抽样汉字拼音键一致（含生僻字兜底）', () {
    final cases = golden['pinyin'] as List<dynamic>;
    expect(cases.length, greaterThan(500));
    var mismatches = <String>[];
    for (final c in cases) {
      final m = c as Map<String, dynamic>;
      final got = PhoneticKey.pinyinKey(m['ch'] as String);
      if (got != m['key']) {
        mismatches.add('${m['ch']} (U+${(m['ch'] as String).runes.first.toRadixString(16)}): '
            'swift=${m['key']} dart=$got');
      }
    }
    expect(mismatches, isEmpty, reason: mismatches.take(20).join('\n'));
  });

  test('looseKey — 平翘舌折叠一致', () {
    for (final c in golden['looseKeys'] as List<dynamic>) {
      final m = c as Map<String, dynamic>;
      expect(PhoneticKey.looseKey(m['key'] as String), m['loose']);
    }
  });

  test('scripts — 23 份稿件的分词 / 键 / 原文范围 / 分段完全一致', () {
    final cases = golden['scripts'] as List<dynamic>;
    expect(cases.length, 23);
    for (final c in cases) {
      final m = c as Map<String, dynamic>;
      final text = m['text'] as String;
      final index = ScriptIndex(text);

      final expectedTokens = m['tokens'] as List<dynamic>;
      expect(index.tokens.length, expectedTokens.length, reason: 'token 数不一致：$text');
      for (var i = 0; i < expectedTokens.length; i++) {
        final e = expectedTokens[i] as Map<String, dynamic>;
        final t = index.tokens[i];
        expect(
          [t.raw, t.key, t.looseKey, t.utf16Start, t.utf16End],
          [e['raw'], e['key'], e['looseKey'], e['start'], e['end']],
          reason: 'token #$i 不一致：$text',
        );
      }

      expect(index.tokenKeys, (m['tokenKeys'] as List<dynamic>).cast<String>(),
          reason: 'tokenKeys 不一致：$text');

      final expectedParagraphs = (m['paragraphs'] as List<dynamic>)
          .map((p) => (start: (p as List<dynamic>)[0] as int, end: p[1] as int))
          .toList();
      expect(index.paragraphs, expectedParagraphs, reason: 'paragraphs 不一致：$text');
    }
  });

  test('follow — 220 组对拍用例 × 全部游标位置结果一致', () {
    final cases = golden['follow'] as List<dynamic>;
    expect(cases.length, 220);
    var checked = 0;
    var mismatches = <String>[];
    for (final c in cases) {
      final m = c as Map<String, dynamic>;
      final scriptText = m['script'] as String;
      final heardText = m['heard'] as String;
      final scriptKeys = ScriptIndex(scriptText).tokenKeys;
      final heardKeys = FollowMatcher.keys(heardText);
      final results = (m['results'] as List<dynamic>).cast<int>();
      expect(results.length, scriptKeys.length + 1);

      final nearWindow = m['nearWindow'] as int;
      final nearMatch = m['nearMatch'] as int;
      final fuzzyWindow = m['fuzzyWindow'] as int;
      final fuzzyMin = (m['fuzzyMin'] as num).toDouble();
      final skipLen = m['skipLen'] as int;

      for (var cursor = 0; cursor < results.length; cursor++) {
        final got = FollowMatcher.follow(
          cursor: cursor,
          script: scriptKeys,
          heard: heardKeys,
          nearWindow: nearWindow,
          nearMatch: nearMatch,
          fuzzyWindow: fuzzyWindow,
          fuzzyMin: fuzzyMin,
          skipLen: skipLen,
        );
        checked++;
        if (got != results[cursor]) {
          mismatches.add('script="$scriptText" heard="$heardText" '
              'params=($nearWindow,$nearMatch,$fuzzyWindow,$fuzzyMin,$skipLen) '
              'cursor=$cursor: swift=${results[cursor]} dart=$got');
        }
      }
    }
    expect(checked, greaterThan(5000));
    expect(mismatches, isEmpty, reason: '${mismatches.length} 处不一致，前 10 条：\n${mismatches.take(10).join('\n')}');
  });

  test('lineBreaks — 108 组断行结果一致', () {
    final cases = golden['lineBreaks'] as List<dynamic>;
    expect(cases.length, 108);
    for (final c in cases) {
      final m = c as Map<String, dynamic>;
      final text = m['text'] as String;
      final breaks = SmartLineBreak.breakBeforeTokenIndices(
        rawText: text,
        tokens: ScriptIndex(text).tokens,
        options: SmartLineBreakOptions(
          maxUnits: (m['maxUnits'] as num).toDouble(),
          minUnits: (m['minUnits'] as num).toDouble(),
        ),
      ).toList()
        ..sort();
      expect(breaks, (m['breaks'] as List<dynamic>).cast<int>(),
          reason: 'text="$text" maxUnits=${m['maxUnits']} minUnits=${m['minUnits']}');
    }
  });

  group('beauty', () {
    test('skinWeight — 11³ 色网格一致（容差 1e-5）', () {
      final beauty = golden['beauty'] as Map<String, dynamic>;
      final grid = beauty['skinGrid'] as List<dynamic>;
      expect(grid.length, 1331);
      for (final c in grid) {
        final m = c as Map<String, dynamic>;
        final r = (m['r'] as int) / 10.0;
        final g = (m['g'] as int) / 10.0;
        final b = (m['b'] as int) / 10.0;
        final w = BeautyTuning.skinWeight(r, g, b);
        expect(w, closeTo((m['w'] as num).toDouble(), 1e-5),
            reason: 'skinWeight(${m['r']},${m['g']},${m['b']})');
      }
    });

    test('tuning 参数映射一致', () {
      final beauty = golden['beauty'] as Map<String, dynamic>;
      final tunings = beauty['tunings'] as List<dynamic>;
      expect(tunings.length, 27);
      for (final c in tunings) {
        final m = c as Map<String, dynamic>;
        final settings = BeautySettings(
          enabled: true,
          smooth: m['smooth'] as int,
          bright: m['bright'] as int,
          clear: m['clear'] as int,
        );
        final t = settings.tuning((m['pixelScale'] as num).toDouble());
        final label = 'smooth=${m['smooth']} bright=${m['bright']} clear=${m['clear']} '
            'scale=${m['pixelScale']}';
        expect(settings.isIdentity, m['isIdentity'], reason: label);
        expect(t.isIdentity, m['tuningIdentity'], reason: label);
        expect(t.blurRadius, closeTo((m['blurRadius'] as num).toDouble(), 1e-5), reason: '$label blurRadius');
        expect(t.smoothBlend, closeTo((m['smoothBlend'] as num).toDouble(), 1e-5), reason: '$label smoothBlend');
        expect(t.brightBlend, closeTo((m['brightBlend'] as num).toDouble(), 1e-5), reason: '$label brightBlend');
        expect(t.sharpness, closeTo((m['sharpness'] as num).toDouble(), 1e-5), reason: '$label sharpness');
        expect(t.sharpenRadius, closeTo((m['sharpenRadius'] as num).toDouble(), 1e-5), reason: '$label sharpenRadius');
        expect(t.skinSharpenKeep, closeTo((m['skinSharpenKeep'] as num).toDouble(), 1e-6), reason: '$label skinSharpenKeep');
      }
    });

    test('肤色 LUT 32³ 一致（总和 + 抽样点）', () {
      final beauty = golden['beauty'] as Map<String, dynamic>;
      final cube = BeautyTuning.makeSkinCubeData(dimension: beauty['lutDim'] as int);
      expect(cube.length, 32 * 32 * 32 * 4);
      var sum = 0.0;
      for (final v in cube) {
        sum += v;
      }
      // Swift 侧用 Float32 中间运算、Dart 用 Float64，单点差 ~1e-7，32768 个点累加后允许 0.05 的误差；
      // 单点精度由下面的抽样点（容差 1e-6）把关。
      expect(sum, closeTo((beauty['lutSum'] as num).toDouble(), 0.05), reason: 'LUT 总和');
      for (final c in beauty['lutSamples'] as List<dynamic>) {
        final m = c as Map<String, dynamic>;
        final idx = m['index'] as int;
        expect(cube[idx], closeTo((m['value'] as num).toDouble(), 1e-6), reason: 'LUT[$idx]');
      }
    });
  });

  group('scroll', () {
    test('FollowSpring — 9 组轨迹（偏移 + 速度）逐步一致', () {
      final scroll = golden['scroll'] as Map<String, dynamic>;
      final springs = scroll['springs'] as List<dynamic>;
      expect(springs.length, 9);
      for (final c in springs) {
        final m = c as Map<String, dynamic>;
        final spring = FollowSpring(
          offset: (m['offset'] as num).toDouble(),
          omega: (m['omega'] as num).toDouble(),
        );
        final target = (m['target'] as num).toDouble();
        final maxOffset = (m['maxOffset'] as num).toDouble();
        final dt = (m['dt'] as num).toDouble();
        final offsets = (m['offsets'] as List<dynamic>).cast<num>();
        final velocities = (m['velocities'] as List<dynamic>).cast<num>();
        final label = 'offset=${m['offset']} omega=${m['omega']} target=$target '
            'maxOffset=$maxOffset dt=$dt';
        for (var i = 0; i < offsets.length; i++) {
          spring.step(to: target, dt: dt, maxOffset: maxOffset);
          expect(spring.offset, closeTo(offsets[i].toDouble(), 1e-6), reason: '$label step $i offset');
          expect(spring.velocity, closeTo(velocities[i].toDouble(), 1e-6), reason: '$label step $i velocity');
        }
        expect(spring.isSettled(at: target), m['settled'], reason: '$label settled');
      }
    });

    test('ScrollTarget.continuousOffset — 144 组一致', () {
      final scroll = golden['scroll'] as Map<String, dynamic>;
      final targets = scroll['targets'] as List<dynamic>;
      expect(targets.length, 144);
      for (final c in targets) {
        final m = c as Map<String, dynamic>;
        final v = ScrollTarget.continuousOffset(
          line: m['line'] as int,
          progress: (m['progress'] as num).toDouble(),
          lineHeight: (m['lineHeight'] as num).toDouble(),
          anchorY: (m['anchorY'] as num).toDouble(),
          maxOffset: (m['maxOffset'] as num).toDouble(),
        );
        expect(v, closeTo((m['value'] as num).toDouble(), 1e-9),
            reason: 'line=${m['line']} progress=${m['progress']}');
      }
    });

    test('ScrollTarget.anchorLine — 120 组一致（含非法行高/行数/越界）', () {
      final scroll = golden['scroll'] as Map<String, dynamic>;
      final cases = scroll['anchorLines'] as List<dynamic>;
      expect(cases.length, 120);
      for (final c in cases) {
        final m = c as Map<String, dynamic>;
        final v = ScrollTarget.anchorLine(
          offset: (m['offset'] as num).toDouble(),
          anchorY: (m['anchorY'] as num).toDouble(),
          lineHeight: (m['lineHeight'] as num).toDouble(),
          lineCount: m['lineCount'] as int,
        );
        expect(v, m['value'], reason: 'offset=${m['offset']} lh=${m['lineHeight']} n=${m['lineCount']}');
      }
    });
  });
}
