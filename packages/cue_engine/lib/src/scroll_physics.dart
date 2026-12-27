import 'dart:math' as math;

/// Phase 1「丝滑引擎」的滚动物理（移植自 `CueCore/ScrollPhysics.swift`）。
///
/// - 跟读目标 → [FollowSpring]（临界阻尼弹簧）平滑追，无过冲、速度连续
/// - 手动拖动 / 惯性 / 回弹由平台滚动视图负责；这里只提供目标位置计算与夹取

/// 临界阻尼弹簧：x(t) = (x0 + (v0 + ω x0)·t)·e^(−ω t)，任意 dt 都稳定
class FollowSpring {
  /// 当前滚动偏移
  double offset;
  /// 当前速度（pt/s）
  double velocity;
  /// 自然频率 ω（越大跟得越紧）。20 ≈ 0.1 秒内走完约 86% 距离
  double omega;

  FollowSpring({this.offset = 0, this.velocity = 0, this.omega = 20});

  /// 直接落位（布局变化 / 初始化用），速度清零
  void reset({required double offset}) {
    this.offset = offset;
    velocity = 0;
  }

  /// 只清速度（停止跟读等）
  void stop() {
    velocity = 0;
  }

  /// 临界阻尼精确解前进一步（任意 dt 都稳定，不会数值爆炸）：
  ///   x(t) = (x0 + (v0 + ω x0) · t) · e^(−ω t)
  ///   v(t) = (v0 − ω (v0 + ω x0) · t) · e^(−ω t)
  /// 其中 x0 = offset − target。到达边界时夹取并清零朝外的速度。
  void step({required double to, required double dt, required double maxOffset}) {
    final bound = math.max(0.0, maxOffset);
    final tgt = math.min(math.max(0.0, to), bound);
    if (dt <= 0) return;
    final t = math.min(dt, 0.1);
    final w = math.max(1.0, omega);
    final x0 = offset - tgt;
    final v0 = velocity;
    final b = v0 + w * x0;
    final e = math.exp(-w * t);
    offset = tgt + (x0 + b * t) * e;
    velocity = (v0 - w * b * t) * e;

    if (offset < 0) {
      offset = 0;
      if (velocity < 0) velocity = 0;
    } else if (offset > bound) {
      offset = bound;
      if (velocity > 0) velocity = 0;
    }
    // 收敛判定：贴到目标且无速度 → 精确落位
    if ((offset - tgt).abs() < 0.05 && velocity.abs() < 0.5) {
      offset = tgt;
      velocity = 0;
    }
  }

  /// 是否已收敛到目标附近
  bool isSettled({required double at, double epsilon = 0.5}) =>
      (offset - at).abs() < epsilon && velocity.abs() < 2;
}

/// 滚动目标位置计算：连续跟读目标 / 锚点对齐 / 偏移反推行号。
class ScrollTarget {
  ScrollTarget._();

  static double clamp(double offset, {required double maxOffset}) =>
      math.min(math.max(0.0, offset), math.max(0.0, maxOffset));

  /// 连续目标：当前行号 + 行内进度（0…1）→ 滚动偏移。
  /// 行顶对齐锚点：progress = 0 时结果同 [anchorOffset]。
  static double continuousOffset({
    required int line,
    required double progress,
    required double lineHeight,
    required double anchorY,
    required double maxOffset,
  }) {
    final p = math.min(math.max(0.0, progress), 1.0);
    final raw = (math.max(0, line) + p) * lineHeight - anchorY;
    return clamp(raw, maxOffset: maxOffset);
  }

  /// 某一行行顶对齐锚点时的偏移（离散目标：跳转 / 拖动松手吸附用）
  static double anchorOffset({
    required int line,
    required double lineHeight,
    required double anchorY,
    required double maxOffset,
  }) =>
      continuousOffset(
        line: line,
        progress: 0,
        lineHeight: lineHeight,
        anchorY: anchorY,
        maxOffset: maxOffset,
      );

  /// 滚动偏移 → 锚点位置对应的行号（用于手动滚动结束后游标接管）
  static int anchorLine({
    required double offset,
    required double anchorY,
    required double lineHeight,
    required int lineCount,
  }) {
    if (lineHeight <= 0 || lineCount <= 0) return 0;
    final raw = (offset + anchorY) / lineHeight;
    return math.max(0, math.min((raw + 0.0001).toInt(), lineCount - 1));
  }
}
