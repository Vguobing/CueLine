package com.cueline.cueline_native

import android.Manifest
import android.app.Activity
import android.content.ContentValues
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.util.Log
import androidx.camera.core.CameraSelector
import androidx.camera.core.DynamicRange
import androidx.camera.core.ImageCapture
import androidx.camera.core.ImageCaptureException
import androidx.camera.core.Preview
import androidx.camera.core.UseCaseGroup
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.video.FallbackStrategy
import androidx.camera.video.MediaStoreOutputOptions
import androidx.camera.video.Quality
import androidx.camera.video.QualitySelector
import androidx.camera.video.Recorder
import androidx.camera.video.Recording
import androidx.camera.video.VideoCapture
import androidx.camera.video.VideoRecordEvent
import androidx.camera.view.PreviewView
import androidx.core.content.ContextCompat
import androidx.core.util.Consumer
import androidx.lifecycle.LifecycleOwner
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.Executor

/**
 * Android 相机控制器（M4）：对应 iOS 参照版 `CameraManager` 的职责，基于 CameraX 1.4：
 * - 预览：Preview → PreviewView（COMPATIBLE / TextureView，适配 Flutter 平台视图混合合成）
 * - 美颜：CameraEffect(SurfaceProcessor) 把 PREVIEW|VIDEO_CAPTURE|IMAGE_CAPTURE 都接到 [BeautyEffectProcessor]
 * - 录制：VideoCapture(Recorder) → MediaStore（支持暂停 / 继续；Finalize 后即入相册）
 * - 拍照：ImageCapture → MediaStore 相册
 *
 * 只在主线程调用；状态变化经 [onStateChanged] / [onPhotoResult] 通知插件层发事件。
 */
class CameraController(
    private val context: Context,
    private val onStateChanged: () -> Unit,
    private val onPhotoResult: (Boolean, String?) -> Unit,
) {
    private val mainHandler = Handler(Looper.getMainLooper())
    private val mainExecutor = Executor { r -> mainHandler.post(r) }

    var activity: Activity? = null

    private var recordingFlag = false
    private var pausedFlag = false
    private var status = ""

    val isRecording: Boolean get() = recordingFlag
    val isPaused: Boolean get() = pausedFlag
    val statusText: String get() = status

    fun snapshot(): Map<String, Any?> = mapOf(
        "isRecording" to recordingFlag,
        "isPaused" to pausedFlag,
        "statusText" to status,
    )

    private fun setState(rec: Boolean = recordingFlag, paused: Boolean = pausedFlag, newStatus: String = status) {
        if (rec == recordingFlag && paused == pausedFlag && newStatus == status) return
        recordingFlag = rec
        pausedFlag = paused
        status = newStatus
        onStateChanged()
    }

    private var provider: ProcessCameraProvider? = null
    private var providerLoading = false
    private val providerCallbacks = mutableListOf<(ProcessCameraProvider?) -> Unit>()

    private var preview: Preview? = null
    private var videoCapture: VideoCapture<Recorder>? = null
    private var imageCapture: ImageCapture? = null
    private var recorder: Recorder? = null
    private var processor: BeautyEffectProcessor? = null
    private var effect: BeautyEffect? = null
    private var previewView: PreviewView? = null
    private var recording: Recording? = null

    private var started = false // configureAndStart 已调用（权限已通过）
    private var bound = false
    private var configFailed = false
    private var unbindAfterRecording = false

    // 美颜参数（未绑定时先记住，绑定后写入 processor）
    private var beautyEnabled = true
    private var beautySmooth = 30
    private var beautyBright = 15
    private var beautyClear = 20

    // MARK: - 生命周期

    /** 进入拍摄页：加载 CameraX 并绑定用例（幂等） */
    fun configureAndStart() {
        if (configFailed) return
        started = true
        if (bound) return
        ensureProvider { bindNow() }
    }

    /** 离开拍摄页 / 进提词台 / 编辑页：解绑并释放 GL（正在录制时先收尾，Finalize 后再解绑） */
    fun stopRunning() {
        if (!bound && processor == null) return
        if (recordingFlag) {
            unbindAfterRecording = true
            stopRecording()
            return
        }
        unbindNow()
    }

    /** 回到拍摄页 / 退出提词台 / 编辑页关闭：重新绑定（未配置过 / 无相机时什么都不做） */
    fun resumeIfConfigured() {
        if (!started || configFailed || bound) return
        ensureProvider { bindNow() }
    }

    fun release() {
        try {
            recording?.stop()
        } catch (_: Throwable) {
        }
        recording = null
        unbindNow()
        activity = null
    }

    fun attachPreviewView(view: PreviewView) {
        previewView = view
        if (bound) {
            preview?.setSurfaceProvider(view.surfaceProvider)
        } else if (started && !configFailed) {
            ensureProvider { bindNow() }
        }
    }

    fun detachPreviewView(view: PreviewView) {
        if (previewView === view) {
            previewView = null
            try {
                preview?.setSurfaceProvider(null)
            } catch (_: Throwable) {
            }
        }
    }

    private fun ensureProvider(callback: (ProcessCameraProvider?) -> Unit) {
        val p = provider
        if (p != null) {
            callback(p)
            return
        }
        providerCallbacks.add(callback)
        if (providerLoading) return
        providerLoading = true
        val future = ProcessCameraProvider.getInstance(context)
        future.addListener({
            providerLoading = false
            val loaded = try {
                future.get()
            } catch (e: Throwable) {
                Log.e(TAG, "ProcessCameraProvider failed", e)
                null
            }
            if (loaded != null) provider = loaded
            val cbs = providerCallbacks.toList()
            providerCallbacks.clear()
            for (cb in cbs) cb(loaded)
        }, mainExecutor)
    }

    private fun bindNow() {
        if (bound || configFailed) return
        val p = provider ?: return
        val act = activity ?: return
        val owner = act as? LifecycleOwner ?: return
        val view = previewView ?: return // 等平台视图挂上再绑
        if (!p.hasCamera(CameraSelector.DEFAULT_FRONT_CAMERA)) {
            configFailed = true
            setState(newStatus = "相机不可用")
            return
        }
        // 先带美颜效果绑定；失败则退回无效果（保证预览/录制/拍照可用）
        if (tryBind(p, owner, view, withBeauty = true)) return
        if (tryBind(p, owner, view, withBeauty = false)) return
        configFailed = true
        setState(newStatus = "相机不可用")
    }

    private fun tryBind(
        p: ProcessCameraProvider,
        owner: LifecycleOwner,
        view: PreviewView,
        withBeauty: Boolean,
    ): Boolean {
        try {
            p.unbindAll()
            val newPreview = Preview.Builder().build().also { it.setSurfaceProvider(view.surfaceProvider) }
            // 按相机实际支持的录像画质选质量（模拟器前置摄像头分辨率很低，硬写 FHD 会 bind 失败）
            val supported = try {
                Recorder.getVideoCapabilities(p.getCameraInfo(CameraSelector.DEFAULT_FRONT_CAMERA))
                    .getSupportedQualities(DynamicRange.SDR)
            } catch (e: Throwable) {
                Log.w(TAG, "getSupportedQualities failed", e)
                emptyList()
            }
            Log.i(TAG, "supported video qualities: $supported")
            var newRecorder: Recorder? = null
            var newVideoCapture: VideoCapture<Recorder>? = null
            val builder = UseCaseGroup.Builder().addUseCase(newPreview)
            if (supported.isNotEmpty()) {
                val ordered = listOf(Quality.UHD, Quality.FHD, Quality.HD, Quality.SD).filter { supported.contains(it) }
                val selector: QualitySelector = if (ordered.isNotEmpty()) {
                    QualitySelector.fromOrderedList(ordered, FallbackStrategy.lowerQualityOrHigherThan(ordered.last()))
                } else {
                    QualitySelector.from(supported.first())
                }
                val rec = Recorder.Builder().setQualitySelector(selector).build()
                val vc = VideoCapture.withOutput(rec)
                builder.addUseCase(vc)
                newRecorder = rec
                newVideoCapture = vc
            } else {
                Log.w(TAG, "no supported video quality; recording disabled")
            }
            val newImageCapture = ImageCapture.Builder()
                .setCaptureMode(ImageCapture.CAPTURE_MODE_MINIMIZE_LATENCY)
                .build()
            builder.addUseCase(newImageCapture)
            var newProcessor: BeautyEffectProcessor? = null
            var newEffect: BeautyEffect? = null
            if (withBeauty) {
                val proc = BeautyEffectProcessor()
                proc.enabled = beautyEnabled
                proc.smooth = beautySmooth
                proc.bright = beautyBright
                proc.clear = beautyClear
                proc.onError = { msg -> mainHandler.post { setState(newStatus = msg) } }
                val listener = Consumer<Throwable> { t ->
                    Log.w(TAG, "beauty effect error", t)
                    mainHandler.post { setState(newStatus = "美颜异常：${t.message ?: "未知错误"}") }
                }
                val eff = BeautyEffect(proc.executor(), proc, listener)
                builder.addEffect(eff)
                newProcessor = proc
                newEffect = eff
            }
            p.bindToLifecycle(owner, CameraSelector.DEFAULT_FRONT_CAMERA, builder.build())
            preview = newPreview
            recorder = newRecorder
            videoCapture = newVideoCapture
            imageCapture = newImageCapture
            processor = newProcessor
            effect = newEffect
            bound = true
            return true
        } catch (e: Throwable) {
            Log.w(TAG, "bind failed (beauty=$withBeauty)", e)
            return false
        }
    }

    private fun unbindNow() {
        unbindAfterRecording = false
        try {
            provider?.unbindAll()
        } catch (e: Throwable) {
            Log.w(TAG, "unbindAll failed", e)
        }
        try {
            preview?.setSurfaceProvider(null)
        } catch (_: Throwable) {
        }
        processor?.release()
        processor = null
        effect = null
        preview = null
        videoCapture = null
        imageCapture = null
        recorder = null
        recording = null
        bound = false
    }

    // MARK: - 美颜

    fun setBeauty(enabled: Boolean, smooth: Int, bright: Int, clear: Int) {
        beautyEnabled = enabled
        beautySmooth = smooth
        beautyBright = bright
        beautyClear = clear
        processor?.let {
            it.enabled = enabled
            it.smooth = smooth
            it.bright = bright
            it.clear = clear
        }
    }

    /** 相机权限被拒（提示文案与 iOS 一致） */
    fun onPermissionDenied() {
        setState(newStatus = "相机不可用（可在设置中开启权限）")
    }

    // MARK: - 录制（暂停 / 继续）

    fun startRecording() {
        if (recordingFlag) return
        val rec = recorder
        if (rec == null || !bound) {
            setState(newStatus = "录制失败：相机尚未就绪，请稍后再试")
            return
        }
        try {
            val values = ContentValues().apply {
                put(MediaStore.Video.Media.DISPLAY_NAME, "CueLine_${stamp()}.mp4")
                put(MediaStore.Video.Media.MIME_TYPE, "video/mp4")
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    put(MediaStore.Video.Media.RELATIVE_PATH, Environment.DIRECTORY_MOVIES + "/CueLine")
                }
            }
            val options = MediaStoreOutputOptions.Builder(
                context.contentResolver,
                MediaStore.Video.Media.EXTERNAL_CONTENT_URI,
            ).setContentValues(values).build()
            var pending = rec.prepareRecording(context, options)
            val canAudio = ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) ==
                PackageManager.PERMISSION_GRANTED
            if (canAudio) pending = pending.withAudioEnabled()
            unbindAfterRecording = false
            setState(rec = true, paused = false, newStatus = "")
            recording = pending.start(mainExecutor) { event ->
                mainHandler.post { handleRecordEvent(event) }
            }
        } catch (e: Throwable) {
            Log.e(TAG, "startRecording failed", e)
            recording = null
            setState(rec = false, paused = false, newStatus = "录制失败：${e.message ?: "未知错误"}")
        }
    }

    private fun handleRecordEvent(event: VideoRecordEvent) {
        when (event) {
            is VideoRecordEvent.Finalize -> {
                val wasRecording = recordingFlag
                recording = null
                if (event.hasError()) {
                    val cause = event.cause
                    val msg = "录制失败：${cause?.message ?: "错误码 ${event.error}"}"
                    setState(rec = false, paused = false, newStatus = msg)
                } else if (wasRecording) {
                    // 用户主动停止（stopRecording 已先把状态置为未录制）
                    setState(rec = false, paused = false)
                }
                if (unbindAfterRecording) {
                    unbindAfterRecording = false
                    unbindNow()
                }
            }
            else -> Unit
        }
    }

    fun stopRecording() {
        if (!recordingFlag) return
        setState(rec = false, paused = false)
        val r = recording
        recording = null
        try {
            r?.stop()
        } catch (e: Throwable) {
            Log.w(TAG, "recording.stop failed", e)
        }
        if (unbindAfterRecording) {
            // Finalize 之后才真正解绑，避免打断封装
        }
    }

    fun togglePause() {
        if (!recordingFlag) return
        val r = recording ?: return
        if (pausedFlag) {
            r.resume()
            setState(paused = false)
        } else {
            r.pause()
            setState(paused = true)
        }
    }

    // MARK: - 拍照

    fun capturePhoto() {
        val cap = imageCapture
        if (cap == null || !bound) {
            val msg = "拍照失败：相机尚未就绪"
            setState(newStatus = msg)
            onPhotoResult(false, msg)
            return
        }
        try {
            val values = ContentValues().apply {
                put(MediaStore.Images.Media.DISPLAY_NAME, "CueLine_${stamp()}.jpg")
                put(MediaStore.Images.Media.MIME_TYPE, "image/jpeg")
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    put(MediaStore.Images.Media.RELATIVE_PATH, Environment.DIRECTORY_PICTURES + "/CueLine")
                }
            }
            val options = ImageCapture.OutputFileOptions.Builder(
                context.contentResolver,
                MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
                values,
            ).build()
            cap.takePicture(
                options,
                mainExecutor,
                object : ImageCapture.OnImageSavedCallback {
                    override fun onImageSaved(outputFileResults: ImageCapture.OutputFileResults) {
                        mainHandler.post { onPhotoResult(true, null) }
                    }

                    override fun onError(exception: ImageCaptureException) {
                        val msg = "保存失败：${exception.message ?: "错误码 ${exception.imageCaptureError}"}"
                        mainHandler.post {
                            setState(newStatus = msg)
                            onPhotoResult(false, msg)
                        }
                    }
                },
            )
        } catch (e: Throwable) {
            Log.e(TAG, "takePicture failed", e)
            val msg = "保存失败：${e.message ?: "未知错误"}"
            setState(newStatus = msg)
            onPhotoResult(false, msg)
        }
    }

    private fun stamp(): String = SimpleDateFormat("yyyyMMdd_HHmmss", Locale.US).format(Date())

    companion object {
        private const val TAG = "CueLineCamera"
    }
}
