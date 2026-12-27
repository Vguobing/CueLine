import Foundation

/// 美颜 V1 纯逻辑（V0.0.049）：参数映射 + 肤色掩膜 LUT 生成。
/// 无 CoreImage / AVFoundation 依赖，可在 CueCore 单测里直接验证（`cd CueCore && swift test --enable-xctest`）。
/// 公式与常量来自 `docs/美颜V1-实现方案.md` §1.2 / §1.3：
/// - 磨皮：半分辨率高斯，半径 `7.0 × smooth × pixelScale` px @1080p
/// - 美白：5 点 CIToneCurve（固定曲线），按掩膜 × bright 混合
/// - 清晰：CISharpenLuminance（`1.2 × clear`，半径 `2.0 × pixelScale`），非皮肤 100% / 皮肤 20%
/// - 肤色掩膜：CIColorCubeWithColorSpace 32³ LUT（YCbCr 色度窗口 + 亮度门 + 饱和度上限）

/// 美颜设置（面板 4 个 @AppStorage 键的纯值快照）
public struct BeautySettings: Equatable, Sendable {
    public var enabled: Bool
    /// 磨皮 0…100（步进 5，面板默认 30）
    public var smooth: Int
    /// 美白 0…100（默认 15）
    public var bright: Int
    /// 清晰 0…100（默认 20）
    public var clear: Int

    public init(enabled: Bool = true, smooth: Int = 30, bright: Int = 15, clear: Int = 20) {
        self.enabled = enabled
        self.smooth = smooth
        self.bright = bright
        self.clear = clear
    }

    /// 面板默认值：开 / 30 / 15 / 20
    public static let `default` = BeautySettings()

    /// clamp 到 0…100 后的三项
    public var clampedSmooth: Int { min(100, max(0, smooth)) }
    public var clampedBright: Int { min(100, max(0, bright)) }
    public var clampedClear: Int { min(100, max(0, clear)) }

    /// 总开关关 / 三项全 0 = 原图直通（零滤镜、不进 CIContext）
    public var isIdentity: Bool {
        !enabled || (clampedSmooth == 0 && clampedBright == 0 && clampedClear == 0)
    }

    /// clamp 到 0…100 并换算为滤镜参数；pixelScale = 画面短边 / 1080（1080p → 1.0；720p → 0.667）
    public func tuning(pixelScale: Float) -> BeautyTuning {
        let k = max(0, pixelScale)
        return BeautyTuning(
            smooth: Float(clampedSmooth) / 100.0,
            bright: Float(clampedBright) / 100.0,
            clear: Float(clampedClear) / 100.0,
            pixelScale: k
        )
    }
}

/// 5 点色调曲线的一个点（CIToneCurve inputPointN）
public struct BeautyCurvePoint: Equatable, Sendable {
    public var x: Float
    public var y: Float
    public init(x: Float, y: Float) {
        self.x = x
        self.y = y
    }
}

/// 美颜滤镜参数（由 BeautySettings.tuning(pixelScale:) 生成；所有常量集中在此，真机验收后只调常量不动结构）
public struct BeautyTuning: Equatable, Sendable {
    /// clamp 后 /100（0…1）
    public var smooth: Float
    public var bright: Float
    public var clear: Float
    /// 画面短边 / 1080
    public var pixelScale: Float

    public init(smooth: Float = 0.30, bright: Float = 0.15, clear: Float = 0.20, pixelScale: Float = 1.0) {
        self.smooth = smooth
        self.bright = bright
        self.clear = clear
        self.pixelScale = pixelScale
    }

    /// 三项全 0（该滤镜链段全部跳过）
    public var isIdentity: Bool { smooth == 0 && bright == 0 && clear == 0 }

    /// 磨皮高斯半径（CIGaussianBlur inputRadius，全分辨率单位 px；@1080p 默认 2.1）
    public var blurRadius: Float { 7.0 * smooth * pixelScale }
    /// 磨皮混合权重（乘在肤色掩膜上）
    public var smoothBlend: Float { smooth }
    /// 美白混合权重（乘在肤色掩膜上）
    public var brightBlend: Float { bright }
    /// 清晰锐化强度（CISharpenLuminance inputSharpness；@default 0.24）
    public var sharpness: Float { 1.2 * clear }
    /// 清晰锐化半径（CISharpenLuminance inputRadius；@1080p 2.0）
    public var sharpenRadius: Float { 2.0 * pixelScale }
    /// 皮肤区锐化保留比例（非皮肤 100% / 皮肤 20%）
    public var skinSharpenKeep: Float { 0.2 }

    /// 美白曲线固定 5 点：中间调抬升 + 高光软肩保护（(0,0) (0.25,0.275) (0.5,0.585) (0.75,0.825) (1,1)）
    public var curvePoints: [BeautyCurvePoint] {
        [
            BeautyCurvePoint(x: 0, y: 0),
            BeautyCurvePoint(x: 0.25, y: 0.275),
            BeautyCurvePoint(x: 0.50, y: 0.585),
            BeautyCurvePoint(x: 0.75, y: 0.825),
            BeautyCurvePoint(x: 1, y: 1),
        ]
    }

    // MARK: - 肤色掩膜

    /// smoothstep：x 在 [edge0, edge1] 之间平滑过渡 0→1
    @inline(__always)
    public static func smoothstep(_ edge0: Float, _ edge1: Float, _ x: Float) -> Float {
        guard edge1 > edge0 else { return x < edge0 ? 0 : 1 }
        let t = min(1, max(0, (x - edge0) / (edge1 - edge0)))
        return t * t * (3 - 2 * t)
    }

    /// 肤色软掩膜权重（0…1）：YCbCr 色度窗口 + 亮度门 + 饱和度上限 → 嘴唇/头发/白墙/背景 ≈ 0
    public static func skinWeight(r: Float, g: Float, b: Float) -> Float {
        let y = 0.299 * r + 0.587 * g + 0.114 * b
        let cb = (b - y) * 0.564 + 0.5
        let cr = (r - y) * 0.713 + 0.5
        let mx = max(r, max(g, b))
        let mn = min(r, min(g, b))
        let sat = mx > 0 ? (mx - mn) / mx : 0

        let wCr = smoothstep(0.505, 0.545, cr) * (1 - smoothstep(0.660, 0.720, cr))
        let wCb = smoothstep(0.300, 0.360, cb) * (1 - smoothstep(0.480, 0.530, cb))
        // 亮度门：排黑（<0.10）/ 排高光（>0.99）
        let wY = smoothstep(0.10, 0.20, y) * (1 - smoothstep(0.93, 0.99, y))
        // 排高饱和（口红等）
        let wS = 1 - smoothstep(0.55, 0.75, sat)
        return wCr * wCb * wY * wS
    }

    /// 生成 CIColorCubeWithColorSpace 的 32³ 肤色 LUT：N³ × 4 个 Float32（RGBA，alpha=1，R 最快、G 次之、B 最慢）。
    /// index = ((b·N + g)·N + r)·4；输出 R=G=B=w（CIBlendWithMask 用掩膜亮度）。
    public static func makeSkinCubeData(dimension: Int = 32) -> [Float] {
        let n = max(2, dimension)
        var data = [Float](repeating: 0, count: n * n * n * 4)
        let denom = Float(n - 1)
        var idx = 0
        for b in 0..<n {
            let bf = Float(b) / denom
            for g in 0..<n {
                let gf = Float(g) / denom
                for r in 0..<n {
                    let rf = Float(r) / denom
                    let w = skinWeight(r: rf, g: gf, b: bf)
                    data[idx] = w
                    data[idx + 1] = w
                    data[idx + 2] = w
                    data[idx + 3] = 1
                    idx += 4
                }
            }
        }
        return data
    }
}
