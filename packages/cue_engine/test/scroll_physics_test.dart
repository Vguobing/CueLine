import 'package:cue_engine/cue_engine.dart';
import 'package:test/test.dart';

/// Phase 1 丝滑引擎：滚动物理与连续目标（纯函数）测试
/// （移植自 CueCore/ScrollPhysicsTests.swift）。
void main() {
  // MARK: - FollowSpring（临界阻尼弹簧）

  test('testSpringConvergesWithoutOvershoot — 收敛、单调、无过冲', () {
    final spring = FollowSpring(offset: 0, omega: 20);
    const target = 180.0;
    var last = spring.offset;
    for (var i = 0; i < 240; i++) {
      // 2 秒 @120Hz
      spring.step(to: target, dt: 1.0 / 120.0, maxOffset: 2000);
      expect(spring.offset, lessThanOrEqualTo(target + 0.01), reason: '临界阻尼不得过冲');
      expect(spring.offset, greaterThanOrEqualTo(last - 0.001), reason: '应单调逼近目标');
      last = spring.offset;
    }
    expect(spring.offset, closeTo(target, 0.5), reason: '2 秒内应收敛');
    expect(spring.velocity, closeTo(0, 0.5));
    expect(spring.isSettled(at: target), isTrue);
  });

  test('testSpringDoesNotTeleportOnTargetJump — 目标突变时位置连续：单帧不会瞬移', () {
    final spring = FollowSpring(offset: 0, omega: 20);
    spring.step(to: 300, dt: 1.0 / 120.0, maxOffset: 2000);
    expect(spring.offset, lessThan(10), reason: '目标从 0 跳到 300，第一帧只能走一点点');
    expect(spring.offset, greaterThan(0));
  });

  test('testSpringClampsAtBounds — 越界夹取：贴边停住并清零朝外速度', () {
    final spring = FollowSpring(offset: 90, omega: 20);
    spring.step(to: 500, dt: 1.0 / 120.0, maxOffset: 100);
    expect(spring.offset, lessThanOrEqualTo(100));
    for (var i = 0; i < 200; i++) {
      spring.step(to: 500, dt: 1.0 / 120.0, maxOffset: 100);
    }
    expect(spring.offset, closeTo(100, 0.001));
    expect(spring.velocity, closeTo(0, 0.001));

    final low = FollowSpring(offset: 10, omega: 20);
    for (var i = 0; i < 200; i++) {
      low.step(to: -80, dt: 1.0 / 120.0, maxOffset: 100);
    }
    expect(low.offset, closeTo(0, 0.001));
  });

  test('testSpringLargeDtIsStable — 大 dt（后台恢复）也不会数值爆炸', () {
    final spring = FollowSpring(offset: 0, omega: 20);
    spring.step(to: 100, dt: 5.0, maxOffset: 1000);
    expect(spring.offset, greaterThanOrEqualTo(0));
    expect(spring.offset, lessThanOrEqualTo(100));
  });

  // MARK: - ScrollTarget（连续目标 / 锚点 / 行反推）

  test('testContinuousOffsetInterpolatesWithinLine — 行内连续插值', () {
    const lh = 52.0;
    const anchor = 160.0;
    const maxOff = 10000.0;
    final start = ScrollTarget.continuousOffset(
        line: 5, progress: 0, lineHeight: lh, anchorY: anchor, maxOffset: maxOff);
    expect(start, closeTo(5 * lh - anchor, 0.001));
    final mid = ScrollTarget.continuousOffset(
        line: 5, progress: 0.5, lineHeight: lh, anchorY: anchor, maxOffset: maxOff);
    expect(mid, closeTo(5.5 * lh - anchor, 0.001));
    final end = ScrollTarget.continuousOffset(
        line: 5, progress: 1, lineHeight: lh, anchorY: anchor, maxOffset: maxOff);
    final nextLine = ScrollTarget.anchorOffset(
        line: 6, lineHeight: lh, anchorY: anchor, maxOffset: maxOff);
    expect(end, closeTo(nextLine, 0.001), reason: '行内进度到 1 时与下一行锚点连续衔接');
    // 行内进度单调
    var prev = start;
    for (var i = 0; i <= 10; i++) {
      final p = i / 10.0;
      final v = ScrollTarget.continuousOffset(
          line: 5, progress: p, lineHeight: lh, anchorY: anchor, maxOffset: maxOff);
      expect(v, greaterThanOrEqualTo(prev));
      prev = v;
    }
  });

  test('testContinuousOffsetClamps — 夹取到 [0, maxOffset]', () {
    expect(ScrollTarget.continuousOffset(line: 0, progress: 0, lineHeight: 52, anchorY: 160, maxOffset: 500), 0);
    expect(ScrollTarget.continuousOffset(line: 100, progress: 1, lineHeight: 52, anchorY: 160, maxOffset: 300), 300);
    expect(ScrollTarget.clamp(-5, maxOffset: 100), 0);
    expect(ScrollTarget.clamp(500, maxOffset: 100), 100);
  });

  test('testAnchorLineRoundTrip — 锚点偏移反推回到同一行', () {
    const lh = 52.0;
    const anchor = 160.0;
    const maxOff = 10000.0;
    // 前几行目标为负会被夹到 0（顶部边界），从能被锚定的第一行开始往返验证
    for (var line = 4; line < 20; line++) {
      final off = ScrollTarget.anchorOffset(line: line, lineHeight: lh, anchorY: anchor, maxOffset: maxOff);
      final back = ScrollTarget.anchorLine(offset: off, anchorY: anchor, lineHeight: lh, lineCount: 40);
      expect(back, line, reason: '锚点偏移反推应回到同一行（line=$line）');
    }
    // 顶部边界：偏移 0 时锚点位置上的行是 anchorY / lineHeight
    expect(ScrollTarget.anchorLine(offset: 0, anchorY: anchor, lineHeight: lh, lineCount: 40), 3);
  });

  // MARK: - 审计回归（2026-12-26，docs/审计-Phase1丝滑引擎-20261226.md）

  test('testLineStartContinuousTargetEqualsAnchorOffset — 游标落在第 L 行行首时，连续目标 == 该行锚点偏移', () {
    const lh = 52.5;
    const anchor = 140.0;
    const maxOff = 10000.0;
    for (var line = 1; line < 20; line++) {
      final cont = ScrollTarget.continuousOffset(
          line: line - 1, progress: 1.0, lineHeight: lh, anchorY: anchor, maxOffset: maxOff);
      final anchorOff = ScrollTarget.anchorOffset(
          line: line, lineHeight: lh, anchorY: anchor, maxOffset: maxOff);
      expect(cont, closeTo(anchorOff, 0.001), reason: '第 $line 行行首：连续目标必须等于该行锚点');
    }
    // 反推往返：从锚点偏移能回到同一行（前 1 行被顶部边界 clamp 到 0，从第 2 行起验证）
    for (var line = 2; line < 20; line++) {
      final anchorOff = ScrollTarget.anchorOffset(
          line: line, lineHeight: lh, anchorY: anchor, maxOffset: maxOff);
      final back = ScrollTarget.anchorLine(offset: anchorOff, anchorY: anchor, lineHeight: lh, lineCount: 40);
      expect(back, line, reason: '锚点偏移反推应落在同一行（line=$line）');
    }
  });

  test('testAnchorLineClampsOutOfRangeOffsets — 回弹越界反推应夹到合法范围', () {
    expect(ScrollTarget.anchorLine(offset: -500, anchorY: 140, lineHeight: 52, lineCount: 20), 0);
    expect(ScrollTarget.anchorLine(offset: 999999, anchorY: 140, lineHeight: 52, lineCount: 20), 19);
  });

  test('testSpringStepClampsStartingOutOfBounds — 弹簧起点越界第一帧即夹回', () {
    final high = FollowSpring(offset: 500, omega: 20);
    high.step(to: 500, dt: 1.0 / 120.0, maxOffset: 100);
    expect(high.offset, lessThanOrEqualTo(100));
    final low = FollowSpring(offset: -50, omega: 20);
    low.step(to: 0, dt: 1.0 / 120.0, maxOffset: 100);
    expect(low.offset, greaterThanOrEqualTo(0));
  });
}
