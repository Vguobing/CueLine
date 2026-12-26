import CoreVideo
import Metal
import CueCore

/// 美颜滤镜的 Metal Compute 融合实现（V0.0.049 性能降级链最后一步「自定义内核融合」，不砍功能）。
///
/// 背景：按 `docs/美颜V1-实现方案.md` 的 Core Image 链（肤色 LUT → 清晰 → 磨皮 → 美白，约 12 趟 GPU pass）
/// 在本机真机（A17 Pro / iOS 27.3）实测默认档 12–13 ms/帧（1080p，远超 ≤4 ms 预算；
/// 即使降到 720×1280 + 去掩膜锐化仍约 6–7 ms）。
/// 本内核把整条链压成**两趟**（同一 command buffer，一次同步）：
///   趟 1 `beautyBlurH`：横向 5 抽头高斯（双线性采样，间距 σ = 0.92 × blurRadius px）→ 中间纹理；
///   趟 2 `beautyChain`：纵向 5 抽头高斯（与趟 1 合起来 = 可分离 5×5 等效高斯，σ ≈ 0.92 × blurRadius）
///                      → 肤色掩膜（YCbCr 公式，与 `BeautyTuning.skinWeight` 一致）→ 按 掩膜 × smooth 混合磨皮
///                      → 5 点色调曲线美白（按 掩膜 × bright 混合）→ 亮度 unsharp（十字 5 抽头，非皮肤 100% / 皮肤 20%）
///                      → 写输出 BGRA buffer。
/// 顺序取方案 §3.3 允许的「锐化放最后」：磨皮 → 美白 → 清晰（皮肤只保留 20% 锐化，不会被磨皮加回毛孔）。
///
/// 失败（无 Metal / shader 编译失败 / 纹理缓存失败 / 命令失败）→ `render` 返回 false，
/// 调用方自动退回 `BeautyRenderer` 的 Core Image 链（功能完全一致，只是慢）。
final class BeautyMetalKernel: @unchecked Sendable {
    /// 与 MSL `struct BeautyParams` 布局一致（8 个 Float = 32 字节）
    struct KernelParams {
        var smooth: Float = 0
        var bright: Float = 0
        var clear: Float = 0
        var skinKeep: Float = 0.2
        var sharpness: Float = 0
        /// 高斯抽头间距（px）= 0.92 × blurRadius
        var blurSpacing: Float = 1
        /// 清晰支路 unsharp 参数（保留字段；模糊半径并入 blurSpacing）
        var sharpenOffset: Float = 1
        var pad: Float = 0
    }

    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let blurPipeline: MTLComputePipelineState
    private let chainPipeline: MTLComputePipelineState
    private let textureCache: CVMetalTextureCache
    private var blurTexture: MTLTexture?
    private var blurTextureWidth = 0
    private var blurTextureHeight = 0

    /// 两趟融合内核源码（运行时由 Metal 框架在设备上编译；不依赖 Xcode Metal 工具链）
    private static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct BeautyParams {
        float smooth;
        float bright;
        float clear;
        float skinKeep;
        float sharpness;
        float blurSpacing;
        float sharpenOffset;
        float pad;
    };

    constant float3 kLuma = float3(0.299, 0.587, 0.114);
    // 5 抽头高斯权重（间距 = σ）：中心 1，±1σ 0.6065，±2σ 0.1353 → 归一化
    constant float kBlurW0 = 0.4026;
    constant float kBlurW1 = 0.2442;
    constant float kBlurW2 = 0.0545;

    inline float skinWeight(float3 rgb) {
        float y = dot(rgb, kLuma);
        float cb = (rgb.b - y) * 0.564 + 0.5;
        float cr = (rgb.r - y) * 0.713 + 0.5;
        float mx = max(rgb.r, max(rgb.g, rgb.b));
        float mn = min(rgb.r, min(rgb.g, rgb.b));
        float sat = mx > 0.0 ? (mx - mn) / mx : 0.0;
        float wCr = smoothstep(0.505, 0.545, cr) * (1.0 - smoothstep(0.660, 0.720, cr));
        float wCb = smoothstep(0.300, 0.360, cb) * (1.0 - smoothstep(0.480, 0.530, cb));
        float wY  = smoothstep(0.10, 0.20, y) * (1.0 - smoothstep(0.93, 0.99, y));
        float wS  = 1.0 - smoothstep(0.55, 0.75, sat);
        return wCr * wCb * wY * wS;
    }

    // 5 点色调曲线：(0,0) (0.25,0.275) (0.5,0.585) (0.75,0.825) (1,1)，分段线性
    inline float toneCurve(float x) {
        if (x < 0.25) return 0.275 * (x / 0.25);
        if (x < 0.5) return 0.275 + 0.310 * ((x - 0.25) / 0.25);
        if (x < 0.75) return 0.585 + 0.240 * ((x - 0.5) / 0.25);
        return 0.825 + 0.175 * ((x - 0.75) / 0.25);
    }

    // 趟 1：横向 5 抽头高斯（间距 blurSpacing px，双线性采样）
    kernel void beautyBlurH(texture2d<float, access::sample> src [[texture(0)]],
                            texture2d<float, access::write> dst [[texture(1)]],
                            constant BeautyParams &p [[buffer(0)]],
                            uint2 gid [[thread_position_in_grid]]) {
        int2 size = int2(src.get_width(), src.get_height());
        if (int(gid.x) >= size.x || int(gid.y) >= size.y) return;
        constexpr sampler smp(coord::normalized, filter::linear, address::clamp_to_edge);
        float2 inv = 1.0 / float2(size);
        float2 uv = (float2(gid) + 0.5) * inv;
        float dx = p.blurSpacing * inv.x;
        float4 c = src.sample(smp, uv) * kBlurW0;
        c += (src.sample(smp, uv + float2(dx, 0.0)) + src.sample(smp, uv - float2(dx, 0.0))) * kBlurW1;
        c += (src.sample(smp, uv + float2(2.0 * dx, 0.0)) + src.sample(smp, uv - float2(2.0 * dx, 0.0))) * kBlurW2;
        dst.write(float4(c.rgb, 1.0), gid);
    }

    // 趟 2：纵向 5 抽头高斯（磨皮）+ 色调曲线（美白）+ 亮度 unsharp（清晰）+ 肤色掩膜混合
    kernel void beautyChain(texture2d<float, access::sample> src [[texture(0)]],
                            texture2d<float, access::sample> blurH [[texture(1)]],
                            texture2d<float, access::write> dst [[texture(2)]],
                            constant BeautyParams &p [[buffer(0)]],
                            uint2 gid [[thread_position_in_grid]]) {
        int2 size = int2(src.get_width(), src.get_height());
        if (int(gid.x) >= size.x || int(gid.y) >= size.y) return;
        constexpr sampler smp(coord::normalized, filter::linear, address::clamp_to_edge);
        float2 inv = 1.0 / float2(size);
        float2 uv = (float2(gid) + 0.5) * inv;
        float4 c = src.sample(smp, uv);
        float3 rgb = c.rgb;
        float w = skinWeight(rgb);

        // (0) 纵向 5 抽头高斯（与趟 1 合起来 = 可分离 5×5 等效高斯，σ ≈ 0.92 × blurRadius / 0.85 × sharpenRadius）
        //     磨皮与清晰共用同一份模糊结果（unsharp 的 detail = 原图亮度 − 模糊亮度）
        float3 blurred = c.rgb;
        if (p.smooth > 0.0 || p.clear > 0.0) {
            float dy = p.blurSpacing * inv.y;
            float4 b = blurH.sample(smp, uv) * kBlurW0;
            b += (blurH.sample(smp, uv + float2(0.0, dy)) + blurH.sample(smp, uv - float2(0.0, dy))) * kBlurW1;
            b += (blurH.sample(smp, uv + float2(0.0, 2.0 * dy)) + blurH.sample(smp, uv - float2(0.0, 2.0 * dy))) * kBlurW2;
            blurred = b.rgb;
        }
        // (1) 磨皮：按 掩膜 × smooth 混合
        if (p.smooth > 0.0) {
            rgb = mix(rgb, blurred, w * p.smooth);
        }
        // (2) 美白：5 点色调曲线 → 按 掩膜 × bright 混合
        if (p.bright > 0.0) {
            float3 lifted = float3(toneCurve(rgb.r), toneCurve(rgb.g), toneCurve(rgb.b));
            rgb = mix(rgb, lifted, w * p.bright);
        }
        // (3) 清晰：亮度 unsharp（detail = 原图亮度 − 模糊亮度）→ 非皮肤 100% / 皮肤 20%
        if (p.clear > 0.0) {
            float detail = dot(c.rgb, kLuma) - dot(blurred, kLuma);
            float keep = 1.0 - (1.0 - p.skinKeep) * w;
            rgb += detail * p.sharpness * keep;
        }
        rgb = clamp(rgb, 0.0, 1.0);
        dst.write(float4(rgb, 1.0), gid);
    }
    """

    /// 无 Metal / shader 编译失败 / 管线创建失败 → nil（调用方退回 Core Image 链）
    init?(device: MTLDevice? = MTLCreateSystemDefaultDevice()) {
        guard let device, let queue = device.makeCommandQueue() else { return nil }
        let library: MTLLibrary
        do {
            library = try device.makeLibrary(source: BeautyMetalKernel.shaderSource, options: nil)
        } catch {
            print("[CueLine-VERIFY] 美颜 Metal 内核编译失败：\(error.localizedDescription)")
            return nil
        }
        guard let fnBlur = library.makeFunction(name: "beautyBlurH"),
              let fnChain = library.makeFunction(name: "beautyChain") else { return nil }
        let blurState: MTLComputePipelineState
        let chainState: MTLComputePipelineState
        do {
            blurState = try device.makeComputePipelineState(function: fnBlur)
            chainState = try device.makeComputePipelineState(function: fnChain)
        } catch {
            print("[CueLine-VERIFY] 美颜 Metal 管线创建失败：\(error.localizedDescription)")
            return nil
        }
        var cache: CVMetalTextureCache?
        guard CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &cache) == kCVReturnSuccess,
              let cache else { return nil }
        self.device = device
        self.commandQueue = queue
        self.blurPipeline = blurState
        self.chainPipeline = chainState
        self.textureCache = cache
    }

    // MARK: - 渲染

    /// 输入 / 输出都是 BGRA8 IOSurface CVPixelBuffer（同尺寸，1080×1920 或 720×1280）；
    /// 两趟 compute 完成整条美颜链，失败返回 false（调用方退回 Core Image 链）。
    func render(input: CVPixelBuffer, output: CVPixelBuffer, tuning t: BeautyTuning) -> Bool {
        let w = CVPixelBufferGetWidth(input)
        let h = CVPixelBufferGetHeight(input)
        guard CVPixelBufferGetWidth(output) == w, CVPixelBufferGetHeight(output) == h else { return false }

        var cvIn: CVMetalTexture?
        var cvOut: CVMetalTexture?
        guard CVMetalTextureCacheCreateTextureFromImage(
                    kCFAllocatorDefault, textureCache, input, nil, .bgra8Unorm, w, h, 0, &cvIn) == kCVReturnSuccess,
              let cvIn, let inTex = CVMetalTextureGetTexture(cvIn),
              CVMetalTextureCacheCreateTextureFromImage(
                    kCFAllocatorDefault, textureCache, output, nil, .bgra8Unorm, w, h, 0, &cvOut) == kCVReturnSuccess,
              let cvOut, let outTex = CVMetalTextureGetTexture(cvOut) else { return false }

        // 磨皮与清晰共用一趟可分离高斯：任一非 0 就需要模糊
        let useBlur = t.smooth > 0 || t.clear > 0
        if useBlur, ensureBlurTexture(width: w, height: h) == nil { return false }
        guard let cmd = commandQueue.makeCommandBuffer() else { return false }

        let sigmaSmooth: Float = t.smooth > 0 ? t.blurRadius * 0.92 : 0
        let sigmaSharp: Float = t.clear > 0 ? t.sharpenRadius * 0.85 : 0
        var params = KernelParams(smooth: t.smooth, bright: t.bright, clear: t.clear,
                                  skinKeep: t.skinSharpenKeep, sharpness: t.sharpness,
                                  blurSpacing: max(0.75, sigmaSmooth, sigmaSharp),
                                  sharpenOffset: 0)

        // 趟 1：横向高斯 → 中间纹理（磨皮或清晰非 0 时）
        if useBlur, let blurTex = blurTexture, let enc1 = cmd.makeComputeCommandEncoder() {
            enc1.setComputePipelineState(blurPipeline)
            enc1.setTexture(inTex, index: 0)
            enc1.setTexture(blurTex, index: 1)
            enc1.setBytes(&params, length: MemoryLayout<KernelParams>.stride, index: 0)
            dispatch(enc1, pipeline: blurPipeline, width: w, height: h)
            enc1.endEncoding()
        }

        // 趟 2：纵向高斯 + 美白 + 清晰 + 肤色掩膜混合 → 输出 buffer
        guard let enc2 = cmd.makeComputeCommandEncoder() else { return false }
        enc2.setComputePipelineState(chainPipeline)
        enc2.setTexture(inTex, index: 0)
        enc2.setTexture(useBlur ? (blurTexture ?? inTex) : inTex, index: 1)
        enc2.setTexture(outTex, index: 2)
        enc2.setBytes(&params, length: MemoryLayout<KernelParams>.stride, index: 0)
        dispatch(enc2, pipeline: chainPipeline, width: w, height: h)
        enc2.endEncoding()

        cmd.commit()
        cmd.waitUntilCompleted()
        // cvIn / cvOut 在命令完成后才释放（它们持有 MTLTexture）
        withExtendedLifetime((cvIn, cvOut)) {}
        return cmd.status == .completed
    }

    private func dispatch(_ encoder: MTLComputeCommandEncoder, pipeline: MTLComputePipelineState, width: Int, height: Int) {
        let tw = pipeline.threadExecutionWidth
        let th = max(1, pipeline.maxTotalThreadsPerThreadgroup / tw)
        encoder.dispatchThreadgroups(
            MTLSize(width: (width + tw - 1) / tw, height: (height + th - 1) / th, depth: 1),
            threadsPerThreadgroup: MTLSize(width: tw, height: th, depth: 1))
    }

    /// 磨皮中间纹理（GPU 私有，按尺寸缓存复用；1080×1920 BGRA8 ≈ 8 MB）
    private func ensureBlurTexture(width: Int, height: Int) -> MTLTexture? {
        if let t = blurTexture, blurTextureWidth == width, blurTextureHeight == height { return t }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm,
                                                            width: width, height: height, mipmapped: false)
        desc.usage = [.shaderRead, .shaderWrite]
        desc.storageMode = .private
        guard let tex = device.makeTexture(descriptor: desc) else { return nil }
        blurTexture = tex
        blurTextureWidth = width
        blurTextureHeight = height
        return tex
    }
}
