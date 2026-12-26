import CoreImage
import CoreVideo
import CueCore
import Metal

/// 美颜滤镜渲染器（V0.0.049）：唯一 CIContext + 32³ 肤色 cube + 三条支路（Core Image 原方案链），
/// 以及真机快路径 `BeautyMetalKernel`（Metal 两趟融合内核，见该文件头注释）。
///
/// 真机默认档实测：Core Image 链 12–13 ms/帧（1080p，超 ≤4 ms 预算）→ 走 Metal 融合内核 ~3.3 ms/帧；
/// Metal 内核不可用 / 失败时自动退回下面的 Core Image 链（功能一致）：
/// 1. 肤色掩膜 `skinMask`：`CIColorCubeWithColorSpace`（32³ LUT，sRGB），三条支路共用，只算一次；
/// 2. 清晰：`CISharpenLuminance`（只锐化亮度）→ 按「非皮肤 100% / 皮肤 20%」的 `1 − 0.8·skin` 掩膜混合；
/// 3. 磨皮：半分辨率 `CIGaussianBlur`（半径 blurRadius×0.5）放大回 → 按「肤色掩膜 × smooth」混合；
/// 4. 美白：`CIToneCurve` 5 点（中间调抬升 + 高光软肩）→ 按「肤色掩膜 × bright」混合。
///
/// 色彩空间全链 sRGB（working = output = sRGB；相机默认不设 P3）。
/// 只在 captureQueue 上调用（CIContext 本身线程安全，单队列使用是为了与输出池 / 录制状态机同域）。
final class BeautyRenderer {
    let context: CIContext
    private let skinCube: Data
    private let cubeDimension: CGFloat = 32
    private let sRGB: CGColorSpace
    /// 快路径：Metal 两趟融合内核（真机实测默认档 ~3.3 ms/帧 @1080p；Core Image 链 12–13 ms/帧）
    let metalKernel: BeautyMetalKernel?

    /// metalDevice 为 nil（模拟器 / 异常）→ 返回 nil，调用方全程降级 bypass（照常预览/录制/拍照，只是没美颜）
    init?(metalDevice: MTLDevice? = MTLCreateSystemDefaultDevice()) {
        guard let metalDevice, let srgb = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        sRGB = srgb
        context = CIContext(mtlDevice: metalDevice, options: [
            .workingColorSpace: srgb,
            .outputColorSpace: srgb,
            // 降级 1（docs/美颜V1-实现方案.md §3.3）：工作格式半精度浮点 RGBAh → RGBA8
            .workingFormat: NSNumber(value: CIFormat.RGBA8.rawValue),
            .cacheIntermediates: false,
            .name: "CueLineBeauty",
        ])
        skinCube = BeautyTuning.makeSkinCubeData(dimension: 32)
            .withUnsafeBufferPointer { Data(buffer: $0) }
        metalKernel = BeautyMetalKernel(device: metalDevice)
        if metalKernel == nil {
            print("[CueLine-VERIFY] 美颜 Metal 融合内核不可用，退回 Core Image 链")
        }
    }

    /// 快路径：Metal 融合内核渲染（input → output，同尺寸 BGRA）；不可用 / 失败返回 false → 调用方走 Core Image 链
    func renderFused(input: CVPixelBuffer, output: CVPixelBuffer, tuning: BeautyTuning) -> Bool {
        guard let metalKernel else { return false }
        return metalKernel.render(input: input, output: output, tuning: tuning)
    }

    /// 构建滤镜图（不渲染）；identity → 原样返回 input（调用方其实会提前走 bypass，不进这里）
    func outputImage(from input: CIImage, tuning t: BeautyTuning) -> CIImage {
        guard !t.isIdentity else { return input }
        let extent = input.extent
        let cube = skinCube
        let dim = cubeDimension
        let cs = sRGB

        func skinMask() -> CIImage {
            let f = CIFilter(name: "CIColorCubeWithColorSpace")!
            f.setValue(input, forKey: kCIInputImageKey)
            f.setValue(dim, forKey: "inputCubeDimension")
            f.setValue(cube, forKey: "inputCubeData")
            f.setValue(cs, forKey: "inputColorSpace")
            return f.outputImage!.cropped(to: extent)
        }
        /// R'=G'=B' = k·w（保持 alpha=1）
        func scaleMask(_ m: CIImage, by k: Float) -> CIImage {
            let f = CIFilter(name: "CIColorMatrix")!
            f.setValue(m, forKey: kCIInputImageKey)
            f.setValue(CIVector(x: CGFloat(k), y: 0, z: 0, w: 0), forKey: "inputRVector")
            f.setValue(CIVector(x: 0, y: CGFloat(k), z: 0, w: 0), forKey: "inputGVector")
            f.setValue(CIVector(x: 0, y: 0, z: CGFloat(k), w: 0), forKey: "inputBVector")
            f.setValue(CIVector(x: 0, y: 0, z: 0, w: 1), forKey: "inputAVector")
            f.setValue(CIVector(x: 0, y: 0, z: 0, w: 0), forKey: "inputBiasVector")
            return f.outputImage!.cropped(to: extent)
        }
        /// R'=G'=B' = 1 − (1−keep)·w（非皮肤 100% / 皮肤 keep）
        func inverseMask(_ m: CIImage, keep: Float) -> CIImage {
            let k = CGFloat(-(1 - keep))
            let f = CIFilter(name: "CIColorMatrix")!
            f.setValue(m, forKey: kCIInputImageKey)
            f.setValue(CIVector(x: k, y: 0, z: 0, w: 0), forKey: "inputRVector")
            f.setValue(CIVector(x: 0, y: k, z: 0, w: 0), forKey: "inputGVector")
            f.setValue(CIVector(x: 0, y: 0, z: k, w: 0), forKey: "inputBVector")
            f.setValue(CIVector(x: 0, y: 0, z: 0, w: 1), forKey: "inputAVector")
            f.setValue(CIVector(x: 1, y: 1, z: 1, w: 0), forKey: "inputBiasVector")
            return f.outputImage!.cropped(to: extent)
        }
        /// mask=0 → base，mask=1 → top
        func blend(_ top: CIImage, over base: CIImage, mask: CIImage) -> CIImage {
            let f = CIFilter(name: "CIBlendWithMask")!
            f.setValue(top, forKey: kCIInputImageKey)
            f.setValue(base, forKey: kCIInputBackgroundImageKey)
            f.setValue(mask, forKey: kCIInputMaskImageKey)
            return f.outputImage!.cropped(to: extent)
        }
        /// 半分辨率高斯磨皮：缩 0.5 → clampedToExtent → 高斯（半径 ×0.5）→ 裁回半尺寸 → 放大 2× → 裁回原范围
        func blurHalfRes(_ img: CIImage, radius: Float) -> CIImage {
            let s: CGFloat = 0.5
            let small = img.transformed(by: CGAffineTransform(scaleX: s, y: s))
            let f = CIFilter(name: "CIGaussianBlur")!
            f.setValue(small.clampedToExtent(), forKey: kCIInputImageKey)
            f.setValue(radius * Float(s), forKey: kCIInputRadiusKey)
            let b = f.outputImage!.cropped(to: small.extent)
            return b.transformed(by: CGAffineTransform(scaleX: 1 / s, y: 1 / s)).cropped(to: extent)
        }

        var cur = input
        var maskCache: CIImage?
        func mask() -> CIImage {
            if let m = maskCache { return m }
            let m = skinMask()
            maskCache = m
            return m
        }

        // (1) 清晰：亮度锐化；非皮肤 100%、皮肤 20%（不把磨皮抹掉的毛孔加回来）
        if t.clear > 0 {
            let f = CIFilter(name: "CISharpenLuminance")!
            f.setValue(cur, forKey: kCIInputImageKey)
            f.setValue(t.sharpness, forKey: "inputSharpness")
            f.setValue(t.sharpenRadius, forKey: "inputRadius")
            cur = blend(f.outputImage!.cropped(to: extent), over: cur,
                        mask: inverseMask(mask(), keep: t.skinSharpenKeep))
        }
        // (2) 磨皮：半分辨率高斯 → 肤色掩膜 × smooth 混合
        if t.smooth > 0 {
            cur = blend(blurHalfRes(cur, radius: t.blurRadius), over: cur,
                        mask: scaleMask(mask(), by: t.smoothBlend))
        }
        // (3) 美白：5 点 tone curve → 肤色掩膜 × bright 混合
        if t.bright > 0 {
            let f = CIFilter(name: "CIToneCurve")!
            f.setValue(cur, forKey: kCIInputImageKey)
            for (i, p) in t.curvePoints.enumerated() {
                f.setValue(CIVector(x: CGFloat(p.x), y: CGFloat(p.y)), forKey: "inputPoint\(i)")
            }
            cur = blend(f.outputImage!.cropped(to: extent), over: cur,
                        mask: scaleMask(mask(), by: t.brightBlend))
        }
        return cur.cropped(to: extent)
    }

    /// 渲染到输出 pixelBuffer（BGRA，IOSurface）；失败返回 false（调用方计数，连续失败 3 次降级 bypass）
    func render(_ image: CIImage, to pixelBuffer: CVPixelBuffer) -> Bool {
        let dest = CIRenderDestination(pixelBuffer: pixelBuffer)
        dest.colorSpace = sRGB
        do {
            let task = try context.startTask(toRender: image, to: dest)
            try task.waitUntilCompleted()
            return true
        } catch {
            return false
        }
    }

    /// 拍照：最新帧 CIImage → CGImage（RGBA8，sRGB）
    func makeCGImage(from image: CIImage) -> CGImage? {
        context.createCGImage(image, from: image.extent, format: .RGBA8, colorSpace: sRGB)
    }

    /// 无 Metal 设备时的兜底 CIContext（只用于拍照把原始帧转 CGImage；模拟器/异常路径）
    static func makeSoftwareContext() -> CIContext {
        if let srgb = CGColorSpace(name: CGColorSpace.sRGB) {
            return CIContext(options: [.workingColorSpace: srgb, .outputColorSpace: srgb])
        }
        return CIContext()
    }
}
