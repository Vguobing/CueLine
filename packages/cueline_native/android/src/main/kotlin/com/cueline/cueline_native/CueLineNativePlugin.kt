package com.cueline.cueline_native

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.view.WindowManager
import androidx.camera.view.PreviewView
import androidx.core.content.ContextCompat
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import android.content.Context as AndroidContext

/**
 * CueLine 原生插件（Android，M4）：通道名与事件格式与 iOS 版 `CueLineNativePlugin.swift` 完全一致。
 *
 * - MethodChannel `cueline/camera`：ping / getState / configure / stop / resume /
 *   startRecording / stopRecording / togglePause / capturePhoto / setBeauty
 * - EventChannel `cueline/camera_events`：{type: state, isRecording, isPaused, statusText} /
 *   {type: photoSaved, ok, error}
 * - MethodChannel `cueline/speech`：ping / start {locale, contextualStrings} → started|denied|unavailable|failed / stop
 * - EventChannel `cueline/speech_events`：{type: ready|cumulative|level|error|final, ...}
 * - MethodChannel `cueline/display`：getBrightness / setBrightness {value}
 * - PlatformView `cueline/camera_preview`：PreviewView（COMPATIBLE / TextureView）
 */
class CueLineNativePlugin :
    FlutterPlugin,
    ActivityAware,
    io.flutter.plugin.common.PluginRegistry.RequestPermissionsResultListener {

    private val mainHandler = Handler(Looper.getMainLooper())

    private lateinit var context: Context
    private lateinit var cameraController: CameraController
    private lateinit var speechController: SpeechController

    private var cameraSink: EventChannel.EventSink? = null
    private var speechSink: EventChannel.EventSink? = null

    private var activity: Activity? = null

    /**
     * 权限请求队列：Android 同一时刻只受理一个 requestPermissions，并发第二个会被立刻回调「取消」。
     * 进拍摄页时相机会话与语音识别同时发起权限请求，必须排队串行弹窗。
     */
    private data class PendingPermission(
        val permission: String,
        val requestCode: Int,
        val onResult: (Boolean) -> Unit,
    )

    private val permissionQueue = ArrayDeque<PendingPermission>()
    private var permissionInFlight: PendingPermission? = null

    // MARK: - FlutterPlugin

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        cameraController = CameraController(
            context,
            onStateChanged = { emitCameraState() },
            onPhotoResult = { ok, msg -> emitCamera(mapOf("type" to "photoSaved", "ok" to ok, "error" to msg)) },
        )
        speechController = SpeechController(context, emit = { event -> emitSpeech(event) })

        val messenger = binding.binaryMessenger

        MethodChannel(messenger, "cueline/camera").setMethodCallHandler { call, result ->
            handleCamera(call, result)
        }
        EventChannel(messenger, "cueline/camera_events").setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                cameraSink = events
                emitCameraState()
            }

            override fun onCancel(arguments: Any?) {
                cameraSink = null
            }
        })

        MethodChannel(messenger, "cueline/speech").setMethodCallHandler { call, result ->
            handleSpeech(call, result)
        }
        EventChannel(messenger, "cueline/speech_events").setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                speechSink = events
            }

            override fun onCancel(arguments: Any?) {
                speechSink = null
            }
        })

        MethodChannel(messenger, "cueline/display").setMethodCallHandler { call, result ->
            handleDisplay(call, result)
        }

        binding.platformViewRegistry.registerViewFactory(
            "cueline/camera_preview",
            CameraPreviewViewFactory(cameraController),
        )
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        speechController.stop()
        cameraController.release()
        cameraSink = null
        speechSink = null
    }

    // MARK: - ActivityAware

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
        cameraController.activity = binding.activity
        binding.addRequestPermissionsResultListener(this)
    }

    override fun onDetachedFromActivityForConfigChanges() {
        detachActivity()
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        onAttachedToActivity(binding)
    }

    override fun onDetachedFromActivity() {
        detachActivity()
    }

    private fun detachActivity() {
        activity = null
        cameraController.activity = null
        val stale = permissionInFlight
        permissionInFlight = null
        stale?.onResult?.invoke(false)
        while (permissionQueue.isNotEmpty()) {
            permissionQueue.removeFirst().onResult(false)
        }
    }

    private fun requestPermission(permission: String, requestCode: Int, onResult: (Boolean) -> Unit) {
        val act = activity
        if (act == null) {
            onResult(false)
            return
        }
        permissionQueue.addLast(PendingPermission(permission, requestCode, onResult))
        pumpPermissions()
    }

    private fun pumpPermissions() {
        if (permissionInFlight != null) return
        val act = activity
        if (act == null) return
        val next = permissionQueue.removeFirstOrNull() ?: return
        permissionInFlight = next
        act.requestPermissions(arrayOf(next.permission), next.requestCode)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ): Boolean {
        val current = permissionInFlight ?: return false
        if (current.requestCode != requestCode) return false
        permissionInFlight = null
        val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
        try {
            current.onResult(granted)
        } finally {
            pumpPermissions()
        }
        return true
    }

    // MARK: - 事件发送（主线程）

    private fun emitCamera(event: Map<String, Any?>) {
        if (Looper.myLooper() != Looper.getMainLooper()) {
            mainHandler.post { emitCamera(event) }
            return
        }
        cameraSink?.success(event)
    }

    private fun emitCameraState() {
        emitCamera(
            mapOf(
                "type" to "state",
                "isRecording" to cameraController.isRecording,
                "isPaused" to cameraController.isPaused,
                "statusText" to cameraController.statusText,
            ),
        )
    }

    private fun emitSpeech(event: Map<String, Any?>) {
        if (Looper.myLooper() != Looper.getMainLooper()) {
            mainHandler.post { emitSpeech(event) }
            return
        }
        speechSink?.success(event)
    }

    // MARK: - 相机通道

    private fun hasPermission(permission: String): Boolean =
        ContextCompat.checkSelfPermission(context, permission) == PackageManager.PERMISSION_GRANTED

    private fun handleCamera(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "ping" -> result.success(mapOf("platform" to "android", "camera" to true, "speech" to true))
            "getState" -> result.success(cameraController.snapshot())
            "configure" -> {
                if (hasPermission(Manifest.permission.CAMERA)) {
                    cameraController.configureAndStart()
                    result.success(mapOf("granted" to true, "state" to cameraController.snapshot()))
                } else {
                    requestPermission(Manifest.permission.CAMERA, REQ_CAMERA) { granted ->
                        if (granted) {
                            cameraController.configureAndStart()
                            result.success(mapOf("granted" to true, "state" to cameraController.snapshot()))
                        } else {
                            cameraController.onPermissionDenied()
                            result.success(mapOf("granted" to false, "state" to cameraController.snapshot()))
                        }
                    }
                }
            }
            "stop" -> {
                cameraController.stopRunning()
                result.success(cameraController.snapshot())
            }
            "resume" -> {
                cameraController.resumeIfConfigured()
                result.success(cameraController.snapshot())
            }
            "startRecording" -> {
                cameraController.startRecording()
                result.success(cameraController.snapshot())
            }
            "stopRecording" -> {
                cameraController.stopRecording()
                result.success(cameraController.snapshot())
            }
            "togglePause" -> {
                cameraController.togglePause()
                result.success(cameraController.snapshot())
            }
            "capturePhoto" -> {
                cameraController.capturePhoto()
                result.success(null)
            }
            "setBeauty" -> {
                val enabled = (call.argument<Boolean>("enabled")) ?: true
                val smooth = (call.argument<Int>("smooth")) ?: 30
                val bright = (call.argument<Int>("bright")) ?: 15
                val clear = (call.argument<Int>("clear")) ?: 20
                cameraController.setBeauty(enabled, smooth, bright, clear)
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    // MARK: - 语音通道

    private fun handleSpeech(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "ping" -> result.success(mapOf("platform" to "android", "available" to true))
            "start" -> {
                val locale = call.argument<String>("locale") ?: "zh-CN"
                val vocab = call.argument<List<String>>("contextualStrings") ?: emptyList()
                if (hasPermission(Manifest.permission.RECORD_AUDIO)) {
                    startSpeechNow(PendingSpeech(result, locale, vocab))
                } else {
                    requestPermission(Manifest.permission.RECORD_AUDIO, REQ_MIC) { granted ->
                        if (granted) {
                            startSpeechNow(PendingSpeech(result, locale, vocab))
                        } else {
                            result.success("denied")
                        }
                    }
                }
            }
            "stop" -> {
                speechController.stop()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private data class PendingSpeech(
        val result: MethodChannel.Result,
        val locale: String,
        val vocabulary: List<String>,
    )

    private fun startSpeechNow(pending: PendingSpeech) {
        val ok = speechController.start(pending.locale, pending.vocabulary)
        pending.result.success(if (ok) "started" else "unavailable")
    }

    // MARK: - 亮度通道（全屏提词台：窗口级亮度覆盖，不改系统设置）

    private fun handleDisplay(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getBrightness" -> {
                val act = activity
                var value = 0.5
                if (act != null) {
                    val w = act.window.attributes.screenBrightness
                    value = if (w in 0f..1f) {
                        w.toDouble()
                    } else {
                        val sys = Settings.System.getInt(context.contentResolver, Settings.System.SCREEN_BRIGHTNESS, 128)
                        (sys / 255f).coerceIn(0f, 1f).toDouble()
                    }
                }
                result.success(value)
            }
            "setBrightness" -> {
                val args = call.arguments
                val value = when (args) {
                    is Number -> args.toFloat()
                    else -> 0.5f
                }
                val act = activity
                if (act != null) {
                    val attrs = act.window.attributes
                    attrs.screenBrightness = if (value < 0f) {
                        WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                    } else {
                        value.coerceIn(0.01f, 1f)
                    }
                    act.window.attributes = attrs
                }
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    companion object {
        private const val REQ_CAMERA = 4101
        private const val REQ_MIC = 4102
    }
}

/** 相机预览平台视图工厂：PreviewView（COMPATIBLE = TextureView，适配 Flutter 平台视图混合合成） */
class CameraPreviewViewFactory(
    private val controller: CameraController,
) : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: AndroidContext, viewId: Int, args: Any?): PlatformView {
        return CameraPreviewPlatformView(context, controller)
    }
}

class CameraPreviewPlatformView(
    context: AndroidContext,
    private val controller: CameraController,
) : PlatformView {
    private val previewView: PreviewView = PreviewView(context).apply {
        implementationMode = PreviewView.ImplementationMode.COMPATIBLE
        scaleType = PreviewView.ScaleType.FILL_CENTER
    }

    init {
        controller.attachPreviewView(previewView)
    }

    override fun getView(): android.view.View = previewView

    override fun dispose() {
        controller.detachPreviewView(previewView)
    }
}
