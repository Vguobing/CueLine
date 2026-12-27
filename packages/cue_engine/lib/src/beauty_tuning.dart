import 'dart:math' as math;
import 'dart:typed_data';

/// 美颜 V1 纯逻辑（移植自 `CueCore/BeautyTuning.swift`）：参数映射 + 肤色掩膜 LUT 生成。
///
/// 公式与常量来自 `docs/美颜V1-实现方案.md` §1.2 / §1.3：
/// - 磨皮：半分辨率高斯，半径 `7.0 × smooth × pixelScale` px @1080p
/// - 美白：5 点色调曲线（固定曲线），按掩膜 × bright 混合
/// - 清晰：锐化（`1.2 × clear`，半径 `2.0 × pixelScale`），非皮肤 100% / 皮肤 20%
/// - 肤色掩膜：32³ 颜色立方体 LUT（YCbCr 色度窗口 + 亮度门 + 饱和度上限）

/// 美颜设置（面板 4 个存储键的纯值快照）
class BeautySettings {
  bool enabled;

  /// 磨皮 0…100（步进 5，面板默认 30）
  int smooth;

  /// 美白 0…100（默认 15）
  int bright;

  /// 清晰 0…100（默认 20）
  int clear;

  BeautySettings({
    this.enabled = true,
    this.smooth = 30,
    this.bright = 15,
    this.clear = 20,
  });

  /// 面板默认值：开 / 30 / 15 / 20
  static final BeautySettings defaults = BeautySettings();

  /// clamp 到 0…100 后的三项
  int get clampedSmooth => math.min(100, math.max(0, smooth));
  int get clampedBright => math.min(100, math.max(0, bright));
  int get clampedClear => math.min(100, math.max(0, clear));

  /// 总开关关 / 三项全 0 = 原图直通（零滤镜）
  bool get isIdentity =>
      !enabled || (clampedSmooth == 0 && clampedBright == 0 && clampedClear == 0);

  /// clamp 到 0…100 并换算为滤镜参数；pixelScale = 画面短边 / 1080（1080p → 1.0；720p → 0.667）
  BeautyTuning tuning(double pixelScale) {
    final k = math.max(0.0, pixelScale);
    return BeautyTuning(
      smooth: clampedSmooth / 100.0,
      bright: clampedBright / 100.0,
      clear: clampedClear / 100.0,
      pixelScale: k,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is BeautySettings &&
      other.enabled == enabled &&
      other.smooth == smooth &&
      other.bright == bright &&
      other.clear == clear;

  @override
  int get hashCode => Object.hash(enabled, smooth, bright, clear);
}

/// 5 点色调曲线的一个点
class BeautyCurvePoint {
  final double x;
  final double y;
  const BeautyCurvePoint({required this.x, required this.y});

  @override
  bool operator ==(Object other) =>
      other is BeautyCurvePoint && other.x == x && other.y == y;

  @override
  int get hashCode => Object.hash(x, y);
}

/// 美颜滤镜参数（由 `BeautySettings.tuning` 生成；所有常量集中在此）
class BeautyTuning {
  /// clamp 后 /100（0…1）
  final double smooth;
  final double bright;
  final double clear;

  /// 画面短边 / 1080
  final double pixelScale;

  const BeautyTuning({
    this.smooth = 0.30,
    this.bright = 0.15,
    this.clear = 0.20,
    this.pixelScale = 1.0,
  });

  /// 三项全 0（该滤镜链段全部跳过）
  bool get isIdentity => smooth == 0 && bright == 0 && clear == 0;

  /// 磨皮高斯半径（全分辨率单位 px；@1080p 默认 2.1）
  double get blurRadius => 7.0 * smooth * pixelScale;

  /// 磨皮混合权重（乘在肤色掩膜上）
  double get smoothBlend => smooth;

  /// 美白混合权重（乘在肤色掩膜上）
  double get brightBlend => bright;

  /// 清晰锐化强度（@default 0.24）
  double get sharpness => 1.2 * clear;

  /// 清晰锐化半径（@1080p 2.0）
  double get sharpenRadius => 2.0 * pixelScale;

  /// 皮肤区锐化保留比例（非皮肤 100% / 皮肤 20%）
  double get skinSharpenKeep => 0.2;

  /// 美白曲线固定 5 点：中间调抬升 + 高光软肩保护
  /// (0,0) (0.25,0.275) (0.5,0.585) (0.75,0.825) (1,1)
  List<BeautyCurvePoint> get curvePoints => const [
        BeautyCurvePoint(x: 0, y: 0),
        BeautyCurvePoint(x: 0.25, y: 0.275),
        BeautyCurvePoint(x: 0.50, y: 0.585),
        BeautyCurvePoint(x: 0.75, y: 0.825),
        BeautyCurvePoint(x: 1, y: 1),
      ];

  // MARK: - 肤色掩膜

  /// smoothstep：x 在 [edge0, edge1] 之间平滑过渡 0→1
  static double smoothstep(double edge0, double edge1, double x) {
    if (!(edge1 > edge0)) return x < edge0 ? 0 : 1;
    final t = math.min(1.0, math.max(0.0, (x - edge0) / (edge1 - edge0)));
    return t * t * (3 - 2 * t);
  }

  /// 肤色软掩膜权重（0…1）：YCbCr 色度窗口 + 亮度门 + 饱和度上限 → 嘴唇/头发/白墙/背景 ≈ 0
  static double skinWeight(double r, double g, double b) {
    final y = 0.299 * r + 0.587 * g + 0.114 * b;
    final cb = (b - y) * 0.564 + 0.5;
    final cr = (r - y) * 0.713 + 0.5;
    final mx = math.max(r, math.max(g, b));
    final mn = math.min(r, math.min(g, b));
    final sat = mx > 0 ? (mx - mn) / mx : 0.0;

    final wCr = smoothstep(0.505, 0.545, cr) * (1 - smoothstep(0.660, 0.720, cr));
    final wCb = smoothstep(0.300, 0.360, cb) * (1 - smoothstep(0.480, 0.530, cb));
    // 亮度门：排黑（<0.10）/ 排高光（>0.99）
    final wY = smoothstep(0.10, 0.20, y) * (1 - smoothstep(0.93, 0.99, y));
    // 排高饱和（口红等）
    final wS = 1 - smoothstep(0.55, 0.75, sat);
    return wCr * wCb * wY * wS;
  }

  /// 生成 32³ 肤色 LUT：N³ × 4 个 Float32（RGBA，alpha=1，R 最快、G 次之、B 最慢）。
  /// index = ((b·N + g)·N + r)·4；输出 R=G=B=w（混合时取掩膜亮度）。
  static Float32List makeSkinCubeData({int dimension = 32}) {
    final n = math.max(2, dimension);
    final data = Float32List(n * n * n * 4);
    final denom = (n - 1).toDouble();
    var idx = 0;
    for (var b = 0; b < n; b++) {
      final bf = b / denom;
      for (var g = 0; g < n; g++) {
        final gf = g / denom;
        for (var r = 0; r < n; r++) {
          final rf = r / denom;
          final w = skinWeight(rf, gf, bf);
          data[idx] = w;
          data[idx + 1] = w;
          data[idx + 2] = w;
          data[idx + 3] = 1;
          idx += 4;
        }
      }
    }
    return data;
  }

  @override
  bool operator ==(Object other) =>
      other is BeautyTuning &&
      other.smooth == smooth &&
      other.bright == bright &&
      other.clear == clear &&
      other.pixelScale == pixelScale;

  @override
  int get hashCode => Object.hash(smooth, bright, clear, pixelScale);
}
