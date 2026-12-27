package com.cueline.cueline_native

import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.util.Log

/**
 * Android 语音识别控制器（M4 PoC，选型：系统 `SpeechRecognizer`）：
 * 对应 iOS `SFSpeechBackend` 的事件口径——ready / cumulative / level / error / final。
 *
 * 系统识别器一次会话说完一句就结束（onResults）；这里沿用 iOS 的连接方式：
 * 一句结束 → 发 cumulative + final → Dart 侧 VM 0.3 秒后重建驱动再 start（新会话）。
 * 静音超时 / 未匹配（NO_MATCH / SPEECH_TIMEOUT）按 final 处理（等价「自然结束」），
 * 其他错误码走 error → VM 1.5 秒后重连。
 *
 * 只在主线程调用（SpeechRecognizer 要求）。
 */
class SpeechController(
    private val context: Context,
    private val emit: (Map<String, Any?>) -> Unit,
) {
    private var recognizer: SpeechRecognizer? = null
    private var running = false
    private var locale = "zh-CN"
    private var vocabulary: List<String> = emptyList()
    private var readySent = false

    fun isAvailable(): Boolean = SpeechRecognizer.isRecognitionAvailable(context)

    /** 开始识别；返回 false = 识别服务不可用 */
    fun start(locale: String, contextualStrings: List<String>): Boolean {
        stopInternal()
        if (!isAvailable()) return false
        this.locale = locale.ifEmpty { "zh-CN" }
        this.vocabulary = contextualStrings
        running = true
        readySent = false
        val r = try {
            SpeechRecognizer.createSpeechRecognizer(context)
        } catch (e: Throwable) {
            Log.e(TAG, "createSpeechRecognizer failed", e)
            running = false
            return false
        }
        recognizer = r
        r.setRecognitionListener(listener)
        try {
            r.startListening(buildIntent())
        } catch (e: Throwable) {
            Log.e(TAG, "startListening failed", e)
            stopInternal()
            return false
        }
        return true
    }

    fun stop() {
        stopInternal()
    }

    private fun stopInternal() {
        running = false
        val r = recognizer
        recognizer = null
        if (r != null) {
            try {
                r.cancel()
            } catch (_: Throwable) {
            }
            try {
                r.destroy()
            } catch (_: Throwable) {
            }
        }
    }

    private fun buildIntent(): Intent {
        return Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            putExtra(RecognizerIntent.EXTRA_LANGUAGE, locale)
            putExtra(RecognizerIntent.EXTRA_LANGUAGE_PREFERENCE, locale)
            putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
            putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
            // 端侧优先（隐私 + 离线）；设备没有离线包时由系统回退
            putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU && vocabulary.isNotEmpty()) {
                putStringArrayListExtra(RecognizerIntent.EXTRA_BIASING_STRINGS, ArrayList(vocabulary))
            }
        }
    }

    private fun emitReadyOnce() {
        if (!running || readySent) return
        readySent = true
        emit(mapOf("type" to "ready"))
    }

    private fun finishSession() {
        // 会话自然结束：先停掉原生识别器并发 final，Dart 侧会按「自然结束」0.3 秒后重连
        val wasRunning = running
        stopInternal()
        if (wasRunning) emit(mapOf("type" to "final"))
    }

    private val listener = object : RecognitionListener {
        override fun onReadyForSpeech(params: Bundle?) {
            emitReadyOnce()
        }

        override fun onBeginningOfSpeech() {}
        override fun onRmsChanged(rmsdB: Float) {
            if (!running) return
            // rmsdB 常见范围 -2..10 → 峰值 0..1（对应 iOS MicLevel.peak 的 0..1 口径）
            val peak = ((rmsdB + 2f) / 12f).coerceIn(0f, 1f)
            emit(mapOf("type" to "level", "value" to peak.toDouble()))
        }

        override fun onBufferReceived(buffer: ByteArray?) {}
        override fun onEndOfSpeech() {}

        override fun onPartialResults(partialResults: Bundle?) {
            if (!running) return
            val text = partialResults
                ?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                ?.firstOrNull()
                ?.takeIf { it.isNotEmpty() }
                ?: return
            emit(mapOf("type" to "cumulative", "text" to text))
        }

        override fun onResults(results: Bundle?) {
            if (!running) return
            val text = results
                ?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                ?.firstOrNull()
                ?.takeIf { it.isNotEmpty() }
            if (text != null) emit(mapOf("type" to "cumulative", "text" to text))
            finishSession()
        }

        override fun onError(error: Int) {
            if (!running) return
            when (error) {
                // 静音超时 / 没听清：等价「自然结束」，走 final 快速重连
                SpeechRecognizer.ERROR_NO_MATCH,
                SpeechRecognizer.ERROR_SPEECH_TIMEOUT,
                -> finishSession()
                else -> {
                    val msg = "Android SpeechRecognizer 错误码 $error"
                    Log.w(TAG, msg)
                    stopInternal()
                    emit(mapOf("type" to "error", "message" to msg))
                }
            }
        }

        override fun onEvent(eventType: Int, params: Bundle?) {}
    }

    companion object {
        private const val TAG = "CueLineSpeech"
    }
}

