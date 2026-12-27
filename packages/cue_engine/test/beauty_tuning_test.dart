import 'package:cue_engine/cue_engine.dart';
import 'package:test/test.dart';

/// V0.0.049 美颜 V1：BeautyTuning 参数映射 + 肤色掩膜 LUT 纯逻辑单测
/// （移植自 CueCore/BeautyTuningTests.swift，对应 docs/美颜V1-实现方案.md §2.9）。
void main() {
  // MARK: - 1. 默认值与 isIdentity

  test('testDefaultSettings — 默认 30/15/20 且开启 → 不是直通', () {
    final d = BeautySettings.defaults;
    expect(d.enabled, isTrue);
    expect(d.smooth, 30);
    expect(d.bright, 15);
    expect(d.clear, 20);
    expect(d.isIdentity, isFalse, reason: '默认 30/15/20 且开启 → 不是直通');
  });

  test('testIdentityWhenDisabledOrAllZero — 总开关关或三项全 0 = 原图直通', () {
    expect(BeautySettings(enabled: false, smooth: 30, bright: 15, clear: 20).isIdentity, isTrue,
        reason: '总开关关 = 原图直通（即使三项非 0）');
    expect(BeautySettings(enabled: true, smooth: 0, bright: 0, clear: 0).isIdentity, isTrue,
        reason: '三项全 0 = 原图直通');
    expect(BeautySettings(enabled: true, smooth: 5, bright: 0, clear: 0).isIdentity, isFalse);
    expect(BeautySettings(enabled: true, smooth: 0, bright: 5, clear: 0).isIdentity, isFalse);
    expect(BeautySettings(enabled: true, smooth: 0, bright: 0, clear: 5).isIdentity, isFalse);
    expect(BeautySettings(enabled: true, smooth: -20, bright: 0, clear: 0).isIdentity, isTrue,
        reason: '负数 clamp 到 0 后也是直通');
  });

  // MARK: - 2. clamp

  test('testClampOutOfRange — 超范围值 clamp 到 0…1', () {
    final low = BeautySettings(enabled: true, smooth: -10, bright: -300, clear: -1).tuning(1);
    expect(low.smooth, 0);
    expect(low.bright, 0);
    expect(low.clear, 0);
    expect(low.isIdentity, isTrue);

    final high = BeautySettings(enabled: true, smooth: 200, bright: 150, clear: 999).tuning(1);
    expect(high.smooth, closeTo(1, 1e-6));
    expect(high.bright, closeTo(1, 1e-6));
    expect(high.clear, closeTo(1, 1e-6));
    for (final v in [0, 5, 30, 50, 100, 200]) {
      final t = BeautySettings(enabled: true, smooth: v, bright: v, clear: v).tuning(1);
      expect(t.smooth, inInclusiveRange(0, 1));
      expect(t.bright, inInclusiveRange(0, 1));
      expect(t.clear, inInclusiveRange(0, 1));
    }
  });

  // MARK: - 3. 默认 30/15/20 的参数映射（@1080p）

  test('testDefaultMappingAt1080p — 默认 30/15/20 的参数映射（@1080p）', () {
    final t = BeautySettings.defaults.tuning(1.0);
    expect(t.blurRadius, closeTo(2.1, 1e-4));
    expect(t.smoothBlend, closeTo(0.3, 1e-5));
    expect(t.brightBlend, closeTo(0.15, 1e-5));
    expect(t.sharpness, closeTo(0.24, 1e-5));
    expect(t.sharpenRadius, closeTo(2.0, 1e-5));
    expect(t.skinSharpenKeep, closeTo(0.2, 1e-6));
  });

  test('testPixelScale720p — 720p 像素尺度换算', () {
    final t = BeautySettings.defaults.tuning(0.667);
    expect(t.blurRadius, closeTo(1.4, 0.01));
    expect(t.sharpenRadius, closeTo(1.33, 0.01));
    // 混合权重与像素尺度无关
    expect(t.smoothBlend, closeTo(0.3, 1e-5));
    expect(t.brightBlend, closeTo(0.15, 1e-5));
    expect(t.sharpness, closeTo(0.24, 1e-5));
  });

  // MARK: - 4. 单调性与满值

  test('testMonotonicAndFullScale — 单调性、满值与单支路 0', () {
    var prevBlur = -1.0;
    var prevBright = -1.0;
    var prevSharp = -1.0;
    for (var v = 0; v <= 100; v += 5) {
      final t = BeautySettings(enabled: true, smooth: v, bright: v, clear: v).tuning(1);
      expect(t.blurRadius, greaterThanOrEqualTo(prevBlur), reason: 'blurRadius 随 smooth 单调不减');
      expect(t.brightBlend, greaterThanOrEqualTo(prevBright), reason: 'brightBlend 随 bright 单调不减');
      expect(t.sharpness, greaterThanOrEqualTo(prevSharp), reason: 'sharpness 随 clear 单调不减');
      prevBlur = t.blurRadius;
      prevBright = t.brightBlend;
      prevSharp = t.sharpness;
    }
    final maxT = BeautySettings(enabled: true, smooth: 100, bright: 100, clear: 100).tuning(1);
    expect(maxT.blurRadius, closeTo(7.0, 1e-4), reason: '100 档磨皮半径 7.0 px @1080p');
    expect(maxT.sharpness, closeTo(1.2, 1e-4), reason: '100 档清晰 sharpness 1.2');
    expect(maxT.smoothBlend, closeTo(1.0, 1e-6));
    expect(maxT.brightBlend, closeTo(1.0, 1e-6));

    // 单支路 0 = 该支路参数为 0（整段跳过）
    final zeroSmooth = BeautySettings(enabled: true, smooth: 0, bright: 15, clear: 20).tuning(1);
    expect(zeroSmooth.blurRadius, 0);
    expect(zeroSmooth.smoothBlend, 0);
    final zeroBright = BeautySettings(enabled: true, smooth: 30, bright: 0, clear: 20).tuning(1);
    expect(zeroBright.brightBlend, 0);
    final zeroClear = BeautySettings(enabled: true, smooth: 30, bright: 15, clear: 0).tuning(1);
    expect(zeroClear.sharpness, 0);
  });

  // MARK: - 5. 美白曲线

  test('testToneCurvePoints — 美白曲线 5 点', () {
    final pts = const BeautyTuning().curvePoints;
    expect(pts.length, 5);
    const expectedX = [0.0, 0.25, 0.5, 0.75, 1.0];
    const expectedY = [0.0, 0.275, 0.585, 0.825, 1.0];
    for (var i = 0; i < pts.length; i++) {
      expect(pts[i].x, closeTo(expectedX[i], 1e-6), reason: '曲线第 $i 点 x');
      expect(pts[i].y, closeTo(expectedY[i], 1e-6), reason: '曲线第 $i 点 y');
    }
    // 单调递增
    for (var i = 1; i < pts.length; i++) {
      expect(pts[i].y, greaterThan(pts[i - 1].y), reason: '曲线 y 单调递增');
      expect(pts[i].x, greaterThan(pts[i - 1].x), reason: '曲线 x 严格递增');
    }
    // 端点
    expect(pts.first.x, 0);
    expect(pts.first.y, 0);
    expect(pts.last.x, 1);
    expect(pts.last.y, 1);
    // 中灰抬升
    expect(pts[2].y, closeTo(0.585, 1e-6));
    // 高光软肩：0.75→1 段斜率 ≤ 1（不过曝）
    final slope = (pts[4].y - pts[3].y) / (pts[4].x - pts[3].x);
    expect(slope, lessThanOrEqualTo(1.0), reason: '高光段斜率必须 ≤ 1（软肩保护）');
    expect(slope, closeTo(0.7, 1e-5));
    // 中间调抬升方向正确：0.25→0.75 的 y 增量 ≥ x 增量（提亮）
    expect(pts[3].y - pts[1].y, greaterThanOrEqualTo(pts[3].x - pts[1].x));
  });

  // MARK: - 6. 肤色掩膜权重

  test('testSkinWeightTrueSkinIsOne — 真肤色掩膜 ≈ 1', () {
    // 浅肤色 / 深肤色 / 偏白 / 偏黄灯光
    const skins = [
      ('浅肤色', 0.82, 0.64, 0.52),
      ('深肤色', 0.349, 0.239, 0.180),
      ('深肤色2', 0.45, 0.32, 0.25),
      ('偏白肤色', 0.93, 0.82, 0.78),
      ('偏黄灯光', 0.88, 0.72, 0.50),
    ];
    for (final (name, r, g, b) in skins) {
      final w = BeautyTuning.skinWeight(r, g, b);
      expect(w, greaterThanOrEqualTo(0.99), reason: '$name 应被肤色掩膜完全覆盖（w=$w）');
    }
  });

  test('testSkinWeightNonSkinIsZero — 非肤色掩膜 ≈ 0', () {
    const nonSkins = [
      ('嘴唇', 0.722, 0.251, 0.251),
      ('深红唇', 0.80, 0.22, 0.25),
      ('头发', 0.12, 0.10, 0.09),
      ('白墙', 0.8588, 0.8588, 0.8588),
      ('蓝背景', 0.25, 0.45, 0.85),
      ('绿植', 0.20, 0.55, 0.25),
      ('纯黑', 0.0, 0.0, 0.0),
      ('纯白', 1.0, 1.0, 1.0),
    ];
    for (final (name, r, g, b) in nonSkins) {
      final w = BeautyTuning.skinWeight(r, g, b);
      expect(w, lessThan(0.01), reason: '$name 不应被当成皮肤（w=$w）');
    }
  });

  test('testSmoothstepBasics — smoothstep 基础', () {
    expect(BeautyTuning.smoothstep(0, 1, -1), closeTo(0, 1e-6));
    expect(BeautyTuning.smoothstep(0, 1, 2), closeTo(1, 1e-6));
    expect(BeautyTuning.smoothstep(0, 1, 0.5), closeTo(0.5, 1e-6));
    expect(BeautyTuning.smoothstep(0.2, 0.4, 0.25), closeTo(_t(0.25), 1e-6));
  });

  // MARK: - 7. LUT 数据

  test('testSkinCubeDataLayoutAndValues — LUT 布局与数值', () {
    const dim = 32;
    final cube = BeautyTuning.makeSkinCubeData(dimension: dim);
    expect(cube.length, dim * dim * dim * 4, reason: '32³×4 = 131072 个 Float32（512 KB）');

    // 逐项：alpha 恒 1；RGB 三通道相等且在 [0,1]
    var alphaOK = true;
    var rgbEqualOK = true;
    var rangeOK = true;
    for (var i = 0; i < cube.length; i += 4) {
      final w = cube[i];
      if (cube[i + 1] != w || cube[i + 2] != w) rgbEqualOK = false;
      if (cube[i + 3] != 1) alphaOK = false;
      if (w < 0 || w > 1) rangeOK = false;
    }
    expect(alphaOK, isTrue, reason: 'alpha 列必须全为 1');
    expect(rgbEqualOK, isTrue, reason: 'R=G=B=w（取掩膜亮度）');
    expect(rangeOK, isTrue, reason: '掩膜权重必须在 0…1');

    // 索引顺序：R 最快、G 次之、B 最慢 → (((b·N+g)·N+r)·4)
    const n = dim;
    double weight(int r, int g, int b) => cube[((b * n + g) * n + r) * 4];
    // 肤色网格点（r≈25, g≈20, b≈16）→ ≈1
    final skinR = (0.82 * (n - 1)).round();
    final skinG = (0.64 * (n - 1)).round();
    final skinB = (0.52 * (n - 1)).round();
    expect(weight(skinR, skinG, skinB), greaterThanOrEqualTo(0.99), reason: '肤色格点 ≈ 1');
    // 白色（r=g=b=N-1）→ ≈0
    expect(weight(n - 1, n - 1, n - 1), lessThan(0.01), reason: '白色格点 ≈ 0');
    // 纯黑（0,0,0）→ ≈0
    expect(weight(0, 0, 0), lessThan(0.01), reason: '纯黑格点 ≈ 0');
    // 蓝背景格点（r≈8, g≈14, b≈26）→ ≈0
    final blueR = (0.25 * (n - 1)).round();
    final blueG = (0.45 * (n - 1)).round();
    final blueB = (0.85 * (n - 1)).round();
    expect(weight(blueR, blueG, blueB), lessThan(0.01), reason: '蓝背景格点 ≈ 0');
    // 索引自检：((b·N+g)·N+r)·4 处的值必须等于 skinWeight(r/(N-1), g/(N-1), b/(N-1))
    final denom = (n - 1).toDouble();
    for (var r = 0; r < n; r += 5) {
      for (var g = 0; g < n; g += 7) {
        for (var b = 0; b < n; b += 6) {
          final expected = BeautyTuning.skinWeight(r / denom, g / denom, b / denom);
          expect(weight(r, g, b), closeTo(expected, 1e-6),
              reason: 'LUT 索引顺序错误 (r=$r,g=$g,b=$b)');
        }
      }
    }
  });

  test('testMakeSkinCubeDataDimensionGuard — 极小维度不崩（<2 按 2 处理）', () {
    final tiny = BeautyTuning.makeSkinCubeData(dimension: 1);
    expect(tiny.length, 2 * 2 * 2 * 4);
    for (var i = 0; i < tiny.length; i += 4) {
      expect(tiny[i + 3], 1);
    }
  });

  // MARK: - 8. 常量

  test('testSkinSharpenKeepConstant — 皮肤保留 20% 锐化', () {
    expect(const BeautyTuning().skinSharpenKeep, closeTo(0.2, 1e-6),
        reason: '反掩膜公式常量：皮肤保留 20% 锐化');
  });

  test('testTuningIsIdentity — 三项全 0 才是直通', () {
    expect(const BeautyTuning(smooth: 0, bright: 0, clear: 0).isIdentity, isTrue);
    expect(const BeautyTuning(smooth: 0.3, bright: 0, clear: 0).isIdentity, isFalse);
    expect(const BeautyTuning(smooth: 0, bright: 0.15, clear: 0).isIdentity, isFalse);
    expect(const BeautyTuning(smooth: 0, bright: 0, clear: 0.2).isIdentity, isFalse);
  });
}

double _t(double x) {
  final s = (x - 0.2) / 0.2; // 0.25
  return s * s * (3 - 2 * s);
}
