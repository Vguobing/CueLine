import AVFoundation
import CoreImage
import CoreMedia
import CoreVideo
import CueCore
import os

/// 把任意非 Sendable 值跨队列传递的显式盒子（只在生命周期受控的短路径上用）
struct UncheckedSendableBox<T>: @unchecked Sendable {
    let value: T
}

/// 美颜采集引擎（V0.0.049）：VideoDataOutput 的 delegate、滤镜调度、输出 buffer 池、预览入队、探针/丢帧统计。
///
/// 数据流（docs/美颜V1-实现方案.md §2.1）：
/// `AVCaptureVideoDataOutput`（BGRA 1080×1920 竖屏 90°、不镜像）→ captureQueue 串行回调 →
/// 一次滤镜渲染到输出 `CVPixelBuffer`（IOSurface 池）→ 预览（`AVSampleBufferDisplayLayer`）直接显示同一块 outBuf。
///
/// 线程模型：
/// - 所有 AVFoundation 回调、滤镜渲染、输出池、探针统计：只在 `captureQueue`（唯一串行队列）上；
/// - `settings`：`OSAllocatedUnfairLock<BeautySettings>`（MainActor 写、captureQueue 每帧读快照）；
/// - 预览层：弱引用盒子 + 仅主线程访问（`DispatchQueue.main.async`）。
final class BeautyCaptureEngine: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let captureQueue = DispatchQueue(label: "cueline.beauty.capture", qos: .userInitiated)

    private let videoOutput = AVCaptureVideoDataOutput()
    private let renderer: BeautyRenderer?
    private let settingsLock = OSAllocatedUnfairLock(initialState: BeautySettings.default)
    private let previewLock = OSAllocatedUnfairLock<WeakLayerBox?>(initialState: nil)
    private let signposter = OSSignposter(subsystem: "com.cueline", category: "beauty")

    /// 预览层弱引用盒子（@unchecked Sendable：只在主线程解引用）
    private final class WeakLayerBox: @unchecked Sendable {
        weak var layer: AVSampleBufferDisplayLayer?
        init(_ layer: AVSampleBufferDisplayLayer) { self.layer = layer }
    }

    // MARK: - 以下成员只在 captureQueue 上读写

    private var outputPool: CVPixelBufferPool?
    private var poolWidth = 0
    private var poolHeight = 0
    private var previewFormatDescription: CMVideoFormatDescription?
    private var previewFormatWidth = 0
    private var previewFormatHeight = 0
    private var latestImage: CIImage?
    private var consecutiveRenderFailures = 0
    private var rendererDegraded = false
    private var loggedInputFormat = false
    private var bypassByteCheckPending = true
    private var lastRawPTS: CMTime = .invalid

    // 探针（120 帧滑动窗口 ≈ 4 s @30fps）
    private struct ProbeSample {
        let total: Double   // 滤镜链 + 渲染（bypass = memcpy）
        let graph: Double   // CIImage + 滤镜图构建（CI 回退路径）
        let render: Double  // 渲染到 outBuf
        let metal: Bool     // 是否走 Metal 单趟融合内核
    }
    private var probeWindow: [ProbeSample] = []
    private var captureDroppedFrames = 0
    private var writerDroppedFrames = 0
    private var lateFrameGaps = 0
    private var poolFailures = 0
    private var didMetalSelfTest = false

    override init() {
        renderer = BeautyRenderer()
        super.init()
        probeWindow.reserveCapacity(120)
        if renderer == nil {
            print("[CueLine-VERIFY] 美颜不可用：没有可用的 Metal 设备，已降级为原图")
        }
    }

    // MARK: - 配置（MainActor 在 configureAndStart 里同步调用一次）

    /// 挂接视频数据输出（BGRA）；在 session.beginConfiguration()…commitConfiguration() 内调用。
    /// connection 在 startRunning 之前设好：videoRotationAngle = 90（竖屏正向物理旋转）、不镜像（成片与现录制一致）。
    func attach(to session: AVCaptureSession) -> Bool {
        guard session.canAddOutput(videoOutput) else { return false }
        videoOutput.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        ]
        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.setSampleBufferDelegate(self, queue: captureQueue)
        session.addOutput(videoOutput)
        if let connection = videoOutput.connection(with: .video) {
            if connection.isVideoRotationAngleSupported(90) {
                connection.videoRotationAngle = 90
            } else {
                print("[CueLine-VERIFY] 美颜管线：视频连接不支持 90° 旋转，保持默认方向")
            }
            if connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = false
            }
        }
        return true
    }

    // MARK: - MainActor 入口

    /// 美颜参数（面板 4 个 @AppStorage 键）：写锁快照，下一帧起生效（录制中改值也即时生效）
    func setSettings(_ settings: BeautySettings) {
        settingsLock.withLock { $0 = settings }
        captureQueue.async { [weak self] in
            self?.bypassByteCheckPending = true
        }
    }

    /// 预览层挂接 / 摘除（仅 MainActor 调用）；摘除时 flush 掉旧层残留帧
    func attachPreview(_ layer: AVSampleBufferDisplayLayer?) {
        let box = layer.map { WeakLayerBox($0) }
        let old = previewLock.withLock { state -> WeakLayerBox? in
            let previous = state
            state = box
            return previous
        }
        if layer == nil, let old {
            DispatchQueue.main.async { old.layer?.flush() }
        }
    }

    /// 离页 / 停机：清 latestImage、flush 预览、重置帧间隔基准（不重置累计丢帧）
    func reset() {
        captureQueue.async { [weak self] in
            guard let self else { return }
            self.latestImage = nil
            self.lastRawPTS = .invalid
            self.probeWindow.removeAll(keepingCapacity: true)
        }
        if let box = previewLock.withLock({ $0 }) {
            DispatchQueue.main.async { box.layer?.flush() }
        }
    }

    // MARK: - AVCaptureVideoDataOutputSampleBufferDelegate

    func captureOutput(_ output: AVCaptureOutput,
                       didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard output === videoOutput else { return }
        processVideoFrame(sampleBuffer)
    }

    func captureOutput(_ output: AVCaptureOutput,
                       didDrop sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard output === videoOutput else { return }
        captureDroppedFrames += 1
    }

    // MARK: - 每帧处理（captureQueue）

    private func processVideoFrame(_ sampleBuffer: CMSampleBuffer) {
        let frameStart = DispatchTime.now().uptimeNanoseconds
        let totalState = signposter.beginInterval("BeautyFrameTotal", id: signposter.makeSignpostID())
        defer { signposter.endInterval("BeautyFrameTotal", totalState) }

        guard let inputPB = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let rawPTS = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let width = CVPixelBufferGetWidth(inputPB)
        let height = CVPixelBufferGetHeight(inputPB)

        if !loggedInputFormat {
            loggedInputFormat = true
            let fmt = CVPixelBufferGetPixelFormatType(inputPB)
            let fmtStr = fmt == kCVPixelFormatType_32BGRA ? "BGRA" : String(format: "0x%08X", fmt)
            let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            let thermal = ProcessInfo.processInfo.thermalState.rawValue
            print("[CueLine-VERIFY] 美颜管线：输入 \(width)×\(height) \(fmtStr) 低电量=\(lowPower) 热状态=\(thermal)")
        }

        // 帧间隔自检：相邻原始 PTS 间隔 > 1.5×33.3 ms 记晚帧
        if lastRawPTS.isValid {
            let gap = CMTimeGetSeconds(CMTimeSubtract(rawPTS, lastRawPTS))
            if gap > 0.05 { lateFrameGaps += 1 }
        }
        lastRawPTS = rawPTS

        guard let outBuf = makeOutputBuffer(width: width, height: height) else {
            poolFailures += 1
            return
        }

        let settings = settingsLock.withLock { $0 }
        let tuning = settings.tuning(pixelScale: Float(min(width, height)) / 1080.0)
        let bypass = settings.isIdentity || renderer == nil || rendererDegraded

        let renderState = signposter.beginInterval("BeautyFilterRender", id: signposter.makeSignpostID())
        var producedImage: CIImage?
        var graphMs = 0.0
        var renderMs = 0.0
        var usedMetal = false

        if bypass {
            // 原图直通：BGRA 逐行 memcpy（零滤镜、零 CIContext 渲染）
            guard copyPixels(from: inputPB, to: outBuf) else {
                signposter.endInterval("BeautyFilterRender", renderState)
                return
            }
            if bypassByteCheckPending {
                bypassByteCheckPending = false
                let same = pixelsEqual(inputPB, outBuf, width: width, height: height)
                print("[CueLine-VERIFY] 美颜 bypass 逐字节一致=\(same)")
            }
            producedImage = CIImage(cvPixelBuffer: outBuf)
        } else if let renderer {
            let rStart = DispatchTime.now().uptimeNanoseconds
            // DEBUG 一次性自检：Metal 内核零参数（纯读→写）输出必须与输入逐字节一致（验证 BGRA 通道顺序 + 8bit 往返）
            #if DEBUG
            if !didMetalSelfTest {
                didMetalSelfTest = true
                if renderer.renderFused(input: inputPB, output: outBuf,
                                        tuning: BeautyTuning(smooth: 0, bright: 0, clear: 0, pixelScale: 1)) {
                    let same = pixelsEqual(inputPB, outBuf, width: width, height: height)
                    print("[CueLine-VERIFY] 美颜 Metal 内核自检 逐字节一致=\(same)")
                }
            }
            #endif
            // 快路径：Metal 单趟融合内核（真机实测超预算后按方案 §3.3 第 4 步的「自定义内核融合」，不砍功能）
            if renderer.renderFused(input: inputPB, output: outBuf, tuning: tuning) {
                usedMetal = true
                consecutiveRenderFailures = 0
                renderMs = Double(DispatchTime.now().uptimeNanoseconds - rStart) / 1_000_000.0
                producedImage = CIImage(cvPixelBuffer: outBuf)
            } else {
                // 回退：Core Image 原方案滤镜链（功能一致，只是慢）
                let gStart = DispatchTime.now().uptimeNanoseconds
                let inputImage = CIImage(cvPixelBuffer: inputPB)
                let filtered = renderer.outputImage(from: inputImage, tuning: tuning)
                let crStart = DispatchTime.now().uptimeNanoseconds
                graphMs = Double(crStart - gStart) / 1_000_000.0
                if renderer.render(filtered, to: outBuf) {
                    consecutiveRenderFailures = 0
                    producedImage = filtered
                } else {
                    consecutiveRenderFailures += 1
                    if consecutiveRenderFailures >= 3 {
                        rendererDegraded = true
                        print("[CueLine-VERIFY] 美颜不可用：渲染连续失败，已降级为原图")
                    }
                    _ = copyPixels(from: inputPB, to: outBuf)
                    producedImage = inputImage
                }
                renderMs = Double(DispatchTime.now().uptimeNanoseconds - crStart) / 1_000_000.0
            }
        }
        let filterEnd = DispatchTime.now().uptimeNanoseconds
        signposter.endInterval("BeautyFilterRender", renderState)

        latestImage = producedImage

        // 预览：同一块 outBuf → 主线程 enqueue 到 AVSampleBufferDisplayLayer
        if let sb = makePreviewSampleBuffer(from: outBuf, pts: rawPTS) {
            enqueuePreview(sb)
        }

        // 探针：每 120 帧打一行
        probeWindow.append(ProbeSample(total: Double(filterEnd - frameStart) / 1_000_000.0,
                                       graph: graphMs, render: renderMs, metal: usedMetal))
        if probeWindow.count >= 120 {
            logProbe(bypass: bypass)
        }
    }

    // MARK: - 输出 buffer 池

    private func makeOutputBuffer(width: Int, height: Int) -> CVPixelBuffer? {
        if outputPool == nil || poolWidth != width || poolHeight != height {
            let attrs: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:] as CFDictionary,
                kCVPixelBufferMetalCompatibilityKey as String: true,
            ]
            var pool: CVPixelBufferPool?
            let status = CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attrs as CFDictionary, &pool)
            if status == kCVReturnSuccess, let pool {
                outputPool = pool
                poolWidth = width
                poolHeight = height
            } else {
                return nil
            }
        }
        guard let outputPool else { return nil }
        var pb: CVPixelBuffer?
        let status = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, outputPool, &pb)
        return status == kCVReturnSuccess ? pb : nil
    }

    /// BGRA 逐行拷贝（按各自 bytesPerRow 步进，只拷有效像素宽）
    private func copyPixels(from src: CVPixelBuffer, to dst: CVPixelBuffer) -> Bool {
        CVPixelBufferLockBaseAddress(src, .readOnly)
        CVPixelBufferLockBaseAddress(dst, [])
        defer {
            CVPixelBufferUnlockBaseAddress(dst, [])
            CVPixelBufferUnlockBaseAddress(src, .readOnly)
        }
        guard let srcBase = CVPixelBufferGetBaseAddress(src),
              let dstBase = CVPixelBufferGetBaseAddress(dst),
              CVPixelBufferGetWidth(dst) == CVPixelBufferGetWidth(src),
              CVPixelBufferGetHeight(dst) == CVPixelBufferGetHeight(src) else { return false }
        let rowBytes = CVPixelBufferGetWidth(src) * 4
        let srcStride = CVPixelBufferGetBytesPerRow(src)
        let dstStride = CVPixelBufferGetBytesPerRow(dst)
        let height = CVPixelBufferGetHeight(src)
        for row in 0..<height {
            memcpy(dstBase.advanced(by: row * dstStride), srcBase.advanced(by: row * srcStride), rowBytes)
        }
        return true
    }

    /// bypass 自检：逐行 memcmp（只比有效像素宽）
    private func pixelsEqual(_ a: CVPixelBuffer, _ b: CVPixelBuffer, width: Int, height: Int) -> Bool {
        CVPixelBufferLockBaseAddress(a, .readOnly)
        CVPixelBufferLockBaseAddress(b, .readOnly)
        defer {
            CVPixelBufferUnlockBaseAddress(b, .readOnly)
            CVPixelBufferUnlockBaseAddress(a, .readOnly)
        }
        guard let pa = CVPixelBufferGetBaseAddress(a), let pb = CVPixelBufferGetBaseAddress(b) else { return false }
        let aStride = CVPixelBufferGetBytesPerRow(a)
        let bStride = CVPixelBufferGetBytesPerRow(b)
        let rowBytes = width * 4
        for row in 0..<height {
            if memcmp(pa.advanced(by: row * aStride), pb.advanced(by: row * bStride), rowBytes) != 0 { return false }
        }
        return true
    }

    // MARK: - 预览（AVSampleBufferDisplayLayer）

    private func makePreviewSampleBuffer(from pixelBuffer: CVPixelBuffer, pts: CMTime) -> CMSampleBuffer? {
        let w = CVPixelBufferGetWidth(pixelBuffer)
        let h = CVPixelBufferGetHeight(pixelBuffer)
        if previewFormatDescription == nil || previewFormatWidth != w || previewFormatHeight != h {
            var fd: CMVideoFormatDescription?
            let st = CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault,
                                                                  imageBuffer: pixelBuffer,
                                                                  formatDescriptionOut: &fd)
            guard st == kCVReturnSuccess, let fd else { return nil }
            previewFormatDescription = fd
            previewFormatWidth = w
            previewFormatHeight = h
        }
        guard let fd = previewFormatDescription else { return nil }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30),
                                        presentationTimeStamp: pts,
                                        decodeTimeStamp: .invalid)
        var sb: CMSampleBuffer?
        let status = CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault,
                                                              imageBuffer: pixelBuffer,
                                                              formatDescription: fd,
                                                              sampleTiming: &timing,
                                                              sampleBufferOut: &sb)
        guard status == noErr, let sb else { return nil }
        CMSetAttachment(sb, key: kCMSampleAttachmentKey_DisplayImmediately,
                        value: kCFBooleanTrue, attachmentMode: kCMAttachmentMode_ShouldPropagate)
        return sb
    }

    private func enqueuePreview(_ sb: CMSampleBuffer) {
        guard let layerBox = previewLock.withLock({ $0 }) else { return }
        let box = UncheckedSendableBox(value: sb)
        DispatchQueue.main.async {
            guard let layer = layerBox.layer else { return }
            if layer.status == .failed || layer.error != nil {
                layer.flush()
            }
            if layer.isReadyForMoreMediaData {
                layer.enqueue(box.value)
            }
        }
    }

    // MARK: - 探针

    private func logProbe(bypass: Bool) {
        let n = probeWindow.count
        let sorted = probeWindow.map(\.total).sorted()
        let avg = probeWindow.reduce(0.0) { $0 + $1.total } / Double(n)
        let p95 = sorted[min(n - 1, Int(Double(n) * 0.95))]
        let bypassTag = bypass ? " 美颜=bypass" : ""
        var line = String(format: "[CueLine-VERIFY] 美颜滤镜耗时 帧=%d%@ 平均=%.2fms 95分位=%.2fms 采集丢帧=%d 写盘丢帧=%d",
                          n, bypassTag, avg, p95, captureDroppedFrames, writerDroppedFrames)
        if !bypass {
            let graphAvg = probeWindow.reduce(0.0) { $0 + $1.graph } / Double(n)
            let renderAvg = probeWindow.reduce(0.0) { $0 + $1.render } / Double(n)
            let metalCount = probeWindow.reduce(0) { $0 + ($1.metal ? 1 : 0) }
            if metalCount == n {
                line += String(format: " 内核=metal 渲染=%.2fms", renderAvg)
            } else if metalCount == 0 {
                line += String(format: " 内核=ci 建图=%.2fms 渲染=%.2fms", graphAvg, renderAvg)
            } else {
                line += String(format: " 内核=mixed(%d/%d) 建图=%.2fms 渲染=%.2fms", metalCount, n, graphAvg, renderAvg)
            }
        }
        if lateFrameGaps > 0 { line += " 晚帧间隔=\(lateFrameGaps)" }
        if poolFailures > 0 { line += " 输出池失败=\(poolFailures)" }
        print(line)
        probeWindow.removeAll(keepingCapacity: true)
        bypassByteCheckPending = true
    }
}
