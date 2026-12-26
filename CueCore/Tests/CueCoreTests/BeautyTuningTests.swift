import XCTest
@testable import CueCore

/// V0.0.049 美颜 V1：BeautyTuning 参数映射 + 肤色掩膜 LUT 纯逻辑单测。
/// 对应 `docs/美颜V1-实现方案.md` §2.9（≥10 条）。
final class BeautyTuningTests: XCTestCase {

    // MARK: - 1. 默认值与 isIdentity

    func testDefaultSettings() {
        let d = BeautySettings.default
        XCTAssertTrue(d.enabled)
        XCTAssertEqual(d.smooth, 30)
        XCTAssertEqual(d.bright, 15)
        XCTAssertEqual(d.clear, 20)
        XCTAssertFalse(d.isIdentity, "默认 30/15/20 且开启 → 不是直通")
    }

    func testIdentityWhenDisabledOrAllZero() {
        XCTAssertTrue(BeautySettings(enabled: false, smooth: 30, bright: 15, clear: 20).isIdentity,
                      "总开关关 = 原图直通（即使三项非 0）")
        XCTAssertTrue(BeautySettings(enabled: true, smooth: 0, bright: 0, clear: 0).isIdentity,
                      "三项全 0 = 原图直通")
        XCTAssertFalse(BeautySettings(enabled: true, smooth: 5, bright: 0, clear: 0).isIdentity)
        XCTAssertFalse(BeautySettings(enabled: true, smooth: 0, bright: 5, clear: 0).isIdentity)
        XCTAssertFalse(BeautySettings(enabled: true, smooth: 0, bright: 0, clear: 5).isIdentity)
        XCTAssertTrue(BeautySettings(enabled: true, smooth: -20, bright: 0, clear: 0).isIdentity,
                      "负数 clamp 到 0 后也是直通")
    }

    // MARK: - 2. clamp

    func testClampOutOfRange() {
        let low = BeautySettings(enabled: true, smooth: -10, bright: -300, clear: -1).tuning(pixelScale: 1)
        XCTAssertEqual(low.smooth, 0)
        XCTAssertEqual(low.bright, 0)
        XCTAssertEqual(low.clear, 0)
        XCTAssertTrue(low.isIdentity)

        let high = BeautySettings(enabled: true, smooth: 200, bright: 150, clear: 999).tuning(pixelScale: 1)
        XCTAssertEqual(high.smooth, 1, accuracy: 1e-6)
        XCTAssertEqual(high.bright, 1, accuracy: 1e-6)
        XCTAssertEqual(high.clear, 1, accuracy: 1e-6)
        for v in [0, 5, 30, 50, 100, 200] {
            let t = BeautySettings(enabled: true, smooth: v, bright: v, clear: v).tuning(pixelScale: 1)
            XCTAssertTrue((0...1).contains(t.smooth) && (0...1).contains(t.bright) && (0...1).contains(t.clear),
                          "tuning 的 smooth/bright/clear 必须在 [0,1] 内（v=\(v)）")
        }
    }

    // MARK: - 3. 默认 30/15/20 的参数映射（@1080p）

    func testDefaultMappingAt1080p() {
        let t = BeautySettings.default.tuning(pixelScale: 1.0)
        XCTAssertEqual(t.blurRadius, 2.1, accuracy: 1e-4)
        XCTAssertEqual(t.smoothBlend, 0.3, accuracy: 1e-5)
        XCTAssertEqual(t.brightBlend, 0.15, accuracy: 1e-5)
        XCTAssertEqual(t.sharpness, 0.24, accuracy: 1e-5)
        XCTAssertEqual(t.sharpenRadius, 2.0, accuracy: 1e-5)
        XCTAssertEqual(t.skinSharpenKeep, 0.2, accuracy: 1e-6)
    }

    func testPixelScale720p() {
        let t = BeautySettings.default.tuning(pixelScale: 0.667)
        XCTAssertEqual(t.blurRadius, 1.4, accuracy: 0.01)
        XCTAssertEqual(t.sharpenRadius, 1.33, accuracy: 0.01)
        // 混合权重与像素尺度无关
        XCTAssertEqual(t.smoothBlend, 0.3, accuracy: 1e-5)
        XCTAssertEqual(t.brightBlend, 0.15, accuracy: 1e-5)
        XCTAssertEqual(t.sharpness, 0.24, accuracy: 1e-5)
    }

    // MARK: - 4. 单调性与满值

    func testMonotonicAndFullScale() {
        var prevBlur: Float = -1
        var prevBright: Float = -1
        var prevSharp: Float = -1
        for v in stride(from: 0, through: 100, by: 5) {
            let t = BeautySettings(enabled: true, smooth: v, bright: v, clear: v).tuning(pixelScale: 1)
            XCTAssertGreaterThanOrEqual(t.blurRadius, prevBlur, "blurRadius 随 smooth 单调不减")
            XCTAssertGreaterThanOrEqual(t.brightBlend, prevBright, "brightBlend 随 bright 单调不减")
            XCTAssertGreaterThanOrEqual(t.sharpness, prevSharp, "sharpness 随 clear 单调不减")
            prevBlur = t.blurRadius
            prevBright = t.brightBlend
            prevSharp = t.sharpness
        }
        let maxT = BeautySettings(enabled: true, smooth: 100, bright: 100, clear: 100).tuning(pixelScale: 1)
        XCTAssertEqual(maxT.blurRadius, 7.0, accuracy: 1e-4, "100 档磨皮半径 7.0 px @1080p")
        XCTAssertEqual(maxT.sharpness, 1.2, accuracy: 1e-4, "100 档清晰 sharpness 1.2")
        XCTAssertEqual(maxT.smoothBlend, 1.0, accuracy: 1e-6)
        XCTAssertEqual(maxT.brightBlend, 1.0, accuracy: 1e-6)

        // 单支路 0 = 该支路参数为 0（整段跳过）
        let zeroSmooth = BeautySettings(enabled: true, smooth: 0, bright: 15, clear: 20).tuning(pixelScale: 1)
        XCTAssertEqual(zeroSmooth.blurRadius, 0)
        XCTAssertEqual(zeroSmooth.smoothBlend, 0)
        let zeroBright = BeautySettings(enabled: true, smooth: 30, bright: 0, clear: 20).tuning(pixelScale: 1)
        XCTAssertEqual(zeroBright.brightBlend, 0)
        let zeroClear = BeautySettings(enabled: true, smooth: 30, bright: 15, clear: 0).tuning(pixelScale: 1)
        XCTAssertEqual(zeroClear.sharpness, 0)
    }

    // MARK: - 5. 美白曲线

    func testToneCurvePoints() {
        let pts = BeautyTuning().curvePoints
        XCTAssertEqual(pts.count, 5)
        let expectedX: [Float] = [0, 0.25, 0.5, 0.75, 1]
        let expectedY: [Float] = [0, 0.275, 0.585, 0.825, 1]
        for (i, p) in pts.enumerated() {
            XCTAssertEqual(p.x, expectedX[i], accuracy: 1e-6, "曲线第 \(i) 点 x")
            XCTAssertEqual(p.y, expectedY[i], accuracy: 1e-6, "曲线第 \(i) 点 y")
        }
        // 单调递增
        for i in 1..<pts.count {
            XCTAssertGreaterThan(pts[i].y, pts[i - 1].y, "曲线 y 单调递增")
            XCTAssertGreaterThan(pts[i].x, pts[i - 1].x, "曲线 x 严格递增")
        }
        // 端点
        XCTAssertEqual(pts.first!.x, 0); XCTAssertEqual(pts.first!.y, 0)
        XCTAssertEqual(pts.last!.x, 1); XCTAssertEqual(pts.last!.y, 1)
        // 中灰抬升
        XCTAssertEqual(pts[2].y, 0.585, accuracy: 1e-6)
        // 高光软肩：0.75→1 段斜率 ≤ 1（不过曝）
        let slope = (pts[4].y - pts[3].y) / (pts[4].x - pts[3].x)
        XCTAssertLessThanOrEqual(slope, 1.0, "高光段斜率必须 ≤ 1（软肩保护）")
        XCTAssertEqual(slope, 0.7, accuracy: 1e-5)
        // 中间调抬升方向正确：0.25→0.75 的 y 增量 ≥ x 增量（提亮）
        XCTAssertGreaterThanOrEqual(pts[3].y - pts[1].y, pts[3].x - pts[1].x)
    }

    // MARK: - 6. 肤色掩膜权重

    func testSkinWeightTrueSkinIsOne() {
        // 浅肤色 / 深肤色 / 偏白 / 偏黄灯光
        let skins: [(String, Float, Float, Float)] = [
            ("浅肤色", 0.82, 0.64, 0.52),
            ("深肤色", 0.349, 0.239, 0.180),
            ("深肤色2", 0.45, 0.32, 0.25),
            ("偏白肤色", 0.93, 0.82, 0.78),
            ("偏黄灯光", 0.88, 0.72, 0.50),
        ]
        for (name, r, g, b) in skins {
            let w = BeautyTuning.skinWeight(r: r, g: g, b: b)
            XCTAssertGreaterThanOrEqual(w, 0.99, "\(name) 应被肤色掩膜完全覆盖（w=\(w)）")
        }
    }

    func testSkinWeightNonSkinIsZero() {
        let nonSkins: [(String, Float, Float, Float)] = [
            ("嘴唇", 0.722, 0.251, 0.251),
            ("深红唇", 0.80, 0.22, 0.25),
            ("头发", 0.12, 0.10, 0.09),
            ("白墙", 0.8588, 0.8588, 0.8588),
            ("蓝背景", 0.25, 0.45, 0.85),
            ("绿植", 0.20, 0.55, 0.25),
            ("纯黑", 0, 0, 0),
            ("纯白", 1, 1, 1),
        ]
        for (name, r, g, b) in nonSkins {
            let w = BeautyTuning.skinWeight(r: r, g: g, b: b)
            XCTAssertLessThan(w, 0.01, "\(name) 不应被当成皮肤（w=\(w)）")
        }
    }

    func testSmoothstepBasics() {
        XCTAssertEqual(BeautyTuning.smoothstep(0, 1, -1), 0, accuracy: 1e-6)
        XCTAssertEqual(BeautyTuning.smoothstep(0, 1, 2), 1, accuracy: 1e-6)
        XCTAssertEqual(BeautyTuning.smoothstep(0, 1, 0.5), 0.5, accuracy: 1e-6)
        XCTAssertEqual(BeautyTuning.smoothstep(0.2, 0.4, 0.25), t(0.25), accuracy: 1e-6)
    }

    private func t(_ x: Float) -> Float {
        let s = (x - 0.2) / 0.2 // 0.25
        return s * s * (3 - 2 * s)
    }

    // MARK: - 7. LUT 数据

    func testSkinCubeDataLayoutAndValues() {
        let dim = 32
        let cube = BeautyTuning.makeSkinCubeData(dimension: dim)
        XCTAssertEqual(cube.count, dim * dim * dim * 4, "32³×4 = 131072 个 Float32（512 KB）")

        // 逐项：alpha 恒 1；RGB 三通道相等且在 [0,1]
        var alphaOK = true
        var rgbEqualOK = true
        var rangeOK = true
        for i in stride(from: 0, to: cube.count, by: 4) {
            let w = cube[i]
            if cube[i + 1] != w || cube[i + 2] != w { rgbEqualOK = false }
            if cube[i + 3] != 1 { alphaOK = false }
            if w < 0 || w > 1 { rangeOK = false }
        }
        XCTAssertTrue(alphaOK, "alpha 列必须全为 1")
        XCTAssertTrue(rgbEqualOK, "R=G=B=w（CIBlendWithMask 取掩膜亮度）")
        XCTAssertTrue(rangeOK, "掩膜权重必须在 0…1")

        // 索引顺序：R 最快、G 次之、B 最慢 → (((b·N+g)·N+r)·4)
        let n = dim
        func weight(r: Int, g: Int, b: Int) -> Float {
            cube[((b * n + g) * n + r) * 4]
        }
        // 肤色网格点（r≈25, g≈20, b≈16）→ ≈1
        let skinR = Int((0.82 * Float(n - 1)).rounded())
        let skinG = Int((0.64 * Float(n - 1)).rounded())
        let skinB = Int((0.52 * Float(n - 1)).rounded())
        XCTAssertGreaterThanOrEqual(weight(r: skinR, g: skinG, b: skinB), 0.99, "肤色格点 ≈ 1")
        // 白色（r=g=b=N-1）→ ≈0
        XCTAssertLessThan(weight(r: n - 1, g: n - 1, b: n - 1), 0.01, "白色格点 ≈ 0")
        // 纯黑（0,0,0）→ ≈0
        XCTAssertLessThan(weight(r: 0, g: 0, b: 0), 0.01, "纯黑格点 ≈ 0")
        // 蓝背景格点（r≈8, g≈14, b≈26）→ ≈0
        let blueR = Int((0.25 * Float(n - 1)).rounded())
        let blueG = Int((0.45 * Float(n - 1)).rounded())
        let blueB = Int((0.85 * Float(n - 1)).rounded())
        XCTAssertLessThan(weight(r: blueR, g: blueG, b: blueB), 0.01, "蓝背景格点 ≈ 0")
        // 索引自检：((b·N+g)·N+r)·4 处的值必须等于 skinWeight(r/(N-1), g/(N-1), b/(N-1))（R 最快、G 次之、B 最慢）
        let denom = Float(n - 1)
        for r in stride(from: 0, to: n, by: 5) {
            for g in stride(from: 0, to: n, by: 7) {
                for b in stride(from: 0, to: n, by: 6) {
                    let expected = BeautyTuning.skinWeight(r: Float(r) / denom, g: Float(g) / denom, b: Float(b) / denom)
                    XCTAssertEqual(weight(r: r, g: g, b: b), expected, accuracy: 1e-6,
                                   "LUT 索引顺序错误 (r=\(r),g=\(g),b=\(b))")
                }
            }
        }
    }

    func testMakeSkinCubeDataDimensionGuard() {
        // 极小维度不崩（dimension < 2 时按 2 处理）
        let tiny = BeautyTuning.makeSkinCubeData(dimension: 1)
        XCTAssertEqual(tiny.count, 2 * 2 * 2 * 4)
        for i in stride(from: 0, to: tiny.count, by: 4) {
            XCTAssertEqual(tiny[i + 3], 1)
        }
    }

    // MARK: - 8. 常量

    func testSkinSharpenKeepConstant() {
        XCTAssertEqual(BeautyTuning().skinSharpenKeep, 0.2, accuracy: 1e-6, "反掩膜公式常量：皮肤保留 20% 锐化")
    }

    func testTuningIsIdentity() {
        XCTAssertTrue(BeautyTuning(smooth: 0, bright: 0, clear: 0).isIdentity)
        XCTAssertFalse(BeautyTuning(smooth: 0.3, bright: 0, clear: 0).isIdentity)
        XCTAssertFalse(BeautyTuning(smooth: 0, bright: 0.15, clear: 0).isIdentity)
        XCTAssertFalse(BeautyTuning(smooth: 0, bright: 0, clear: 0.2).isIdentity)
    }
}
