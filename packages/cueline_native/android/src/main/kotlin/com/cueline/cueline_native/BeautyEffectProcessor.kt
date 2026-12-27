package com.cueline.cueline_native

import android.graphics.SurfaceTexture
import android.opengl.EGL14
import android.opengl.EGLConfig
import android.opengl.EGLContext
import android.opengl.EGLDisplay
import android.opengl.EGLExt
import android.opengl.EGLSurface
import android.opengl.GLES11Ext
import android.opengl.GLES20
import android.os.Handler
import android.os.HandlerThread
import android.util.Log
import android.util.Size
import android.view.Surface
import androidx.camera.core.SurfaceOutput
import androidx.camera.core.SurfaceProcessor
import androidx.camera.core.SurfaceRequest
import androidx.core.util.Consumer
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer
import java.util.concurrent.Executor

/**
 * Android 美颜 GLES 处理器（M4）：对应 iOS `BeautyMetalKernel` 的近似实现。
 *
 * CameraX `CameraEffect` 的 `SurfaceProcessor`：相机帧 → SurfaceTexture(OES) → 片元着色器
 * （磨皮 = 3x3 均值模糊按强度混回；清晰 = 原图减模糊做锐化；美白 = 增益提亮）→ 输出 Surface
 * （PREVIEW | VIDEO_CAPTURE | IMAGE_CAPTURE 共用一路输出，由 CameraX 分发给预览 / 编码器 / 拍照）。
 *
 * 所有 GL 操作都在自己的 `HandlerThread` 上串行执行；美颜参数是 volatile 字段，主线程直接写。
 */
class BeautyEffectProcessor : SurfaceProcessor {

    @Volatile var enabled: Boolean = true
    @Volatile var smooth: Int = 30
    @Volatile var bright: Int = 15
    @Volatile var clear: Int = 20

    private val thread = HandlerThread("cueline-gl").apply { start() }
    private val handler = Handler(thread.looper)
    private val glExecutor = Executor { r -> handler.post(r) }

    private var eglDisplay: EGLDisplay = EGL14.EGL_NO_DISPLAY
    private var eglContext: EGLContext = EGL14.EGL_NO_CONTEXT
    private var eglConfig: EGLConfig? = null
    private var pbuffer: EGLSurface = EGL14.EGL_NO_SURFACE
    private var glReady = false

    private var inputTextureId = 0
    private var program = 0
    private var aPosition = 0
    private var aTexCoord = 0
    private var uTexMatrix = 0
    private var uTexel = 0
    private var uEnabled = 0
    private var uSmooth = 0
    private var uBright = 0
    private var uClear = 0

    private var inputSurfaceTexture: SurfaceTexture? = null
    private var inputSurface: Surface? = null

    private var outputSurface: Surface? = null
    private var outputEglSurface: EGLSurface = EGL14.EGL_NO_SURFACE
    private var outputTarget: SurfaceOutput? = null

    private val texMatrix = FloatArray(16)
    private val outMatrix = FloatArray(16)

    private val vertexBuffer: FloatBuffer = ByteBuffer
        .allocateDirect(QUAD_VERTICES.size * 4).order(ByteOrder.nativeOrder()).asFloatBuffer()
        .apply { put(QUAD_VERTICES); position(0) }

    private val texBuffer: FloatBuffer = ByteBuffer
        .allocateDirect(QUAD_TEX_COORDS.size * 4).order(ByteOrder.nativeOrder()).asFloatBuffer()
        .apply { put(QUAD_TEX_COORDS); position(0) }

    @Volatile private var released = false

    /** 着色器创建失败等致命错误：交给 CameraEffect errorListener / 控制器记录 */
    var onError: ((String) -> Unit)? = null

    fun executor(): Executor = glExecutor

    // MARK: - SurfaceProcessor

    override fun onInputSurface(request: SurfaceRequest) {
        if (released) {
            request.willNotProvideSurface()
            return
        }
        if (!ensureGl()) {
            request.willNotProvideSurface()
            return
        }
        val res = request.resolution
        val st = SurfaceTexture(inputTextureId)
        st.setDefaultBufferSize(res.width, res.height)
        val surface = Surface(st)
        inputSurfaceTexture = st
        inputSurface = surface
        st.setOnFrameAvailableListener({ onFrameAvailable(it) }, handler)
        request.provideSurface(surface, glExecutor) { _ ->
            handler.post {
                st.setOnFrameAvailableListener(null)
                st.release()
                surface.release()
                if (inputSurfaceTexture === st) {
                    inputSurfaceTexture = null
                    inputSurface = null
                }
            }
        }
    }

    override fun onOutputSurface(surfaceOutput: SurfaceOutput) {
        if (released) {
            surfaceOutput.close()
            return
        }
        if (!ensureGl()) {
            surfaceOutput.close()
            return
        }
        // 旧输出先解绑
        detachOutputSurface()
        val surface = surfaceOutput.getSurface(glExecutor) { _ ->
            // 输出生命周期结束：CameraX 要求回调里 close
            handler.post {
                if (outputTarget === surfaceOutput) detachOutputSurface()
                try {
                    surfaceOutput.close()
                } catch (_: Throwable) {
                }
            }
        }
        val eglSurface = try {
            EGL14.eglCreateWindowSurface(
                eglDisplay, eglConfig, surface,
                intArrayOf(EGL14.EGL_NONE), 0,
            )
        } catch (e: Throwable) {
            Log.w(TAG, "eglCreateWindowSurface failed", e)
            EGL14.EGL_NO_SURFACE
        }
        outputSurface = surface
        outputEglSurface = eglSurface
        outputTarget = surfaceOutput
    }

    /** 释放全部 GL 资源并退出 GL 线程（控制器解绑相机时调用；释放后不可复用） */
    fun release() {
        released = true
        handler.post {
            detachOutputSurface()
            inputSurfaceTexture?.let {
                it.setOnFrameAvailableListener(null)
                it.release()
            }
            inputSurfaceTexture = null
            inputSurface?.release()
            inputSurface = null
            if (glReady) {
                if (program != 0) GLES20.glDeleteProgram(program)
                if (inputTextureId != 0) GLES20.glDeleteTextures(1, intArrayOf(inputTextureId), 0)
                if (pbuffer !== EGL14.EGL_NO_SURFACE) EGL14.eglDestroySurface(eglDisplay, pbuffer)
                if (eglContext !== EGL14.EGL_NO_CONTEXT) EGL14.eglDestroyContext(eglDisplay, eglContext)
                EGL14.eglMakeCurrent(eglDisplay, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT)
                EGL14.eglReleaseThread()
                EGL14.eglTerminate(eglDisplay)
                glReady = false
            }
            thread.quitSafely()
        }
    }

    // MARK: - GL 线程内部

    private fun onFrameAvailable(st: SurfaceTexture) {
        if (released) return
        st.updateTexImage()
        val eglOut = outputEglSurface
        val out = outputSurface
        val target = outputTarget
        if (eglOut === EGL14.EGL_NO_SURFACE || out == null || target == null) return
        st.getTransformMatrix(texMatrix)
        target.updateTransformMatrix(outMatrix, texMatrix)
        val size: Size = target.size
        if (size.width <= 0 || size.height <= 0) return

        EGL14.eglMakeCurrent(eglDisplay, eglOut, eglOut, eglContext)
        GLES20.glViewport(0, 0, size.width, size.height)
        GLES20.glDisable(GLES20.GL_BLEND)
        GLES20.glDisable(GLES20.GL_DEPTH_TEST)
        GLES20.glClearColor(0f, 0f, 0f, 1f)
        GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT)

        GLES20.glUseProgram(program)
        GLES20.glActiveTexture(GLES20.GL_TEXTURE0)
        GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, inputTextureId)

        GLES20.glUniformMatrix4fv(uTexMatrix, 1, false, outMatrix, 0)
        GLES20.glUniform2f(uTexel, 1f / size.width.coerceAtLeast(1), 1f / size.height.coerceAtLeast(1))
        GLES20.glUniform1f(uEnabled, if (enabled) 1f else 0f)
        GLES20.glUniform1f(uSmooth, (smooth.coerceIn(0, 100)) / 100f)
        GLES20.glUniform1f(uBright, (bright.coerceIn(0, 100)) / 100f)
        GLES20.glUniform1f(uClear, (clear.coerceIn(0, 100)) / 100f)

        vertexBuffer.position(0)
        GLES20.glVertexAttribPointer(aPosition, 2, GLES20.GL_FLOAT, false, 0, vertexBuffer)
        GLES20.glEnableVertexAttribArray(aPosition)
        texBuffer.position(0)
        GLES20.glVertexAttribPointer(aTexCoord, 2, GLES20.GL_FLOAT, false, 0, texBuffer)
        GLES20.glEnableVertexAttribArray(aTexCoord)
        GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
        GLES20.glDisableVertexAttribArray(aPosition)
        GLES20.glDisableVertexAttribArray(aTexCoord)

        EGL14.eglSwapBuffers(eglDisplay, eglOut)
        // 给编码器帧时间戳（录像停顿/帧率正确）
        EGLExt.eglPresentationTimeANDROID(eglDisplay, eglOut, st.timestamp)
    }

    private fun detachOutputSurface() {
        if (outputEglSurface !== EGL14.EGL_NO_SURFACE) {
            EGL14.eglMakeCurrent(eglDisplay, pbuffer, pbuffer, eglContext)
            EGL14.eglDestroySurface(eglDisplay, outputEglSurface)
        }
        outputEglSurface = EGL14.EGL_NO_SURFACE
        outputSurface = null
        outputTarget = null
    }

    private fun ensureGl(): Boolean {
        if (glReady) return true
        try {
            eglDisplay = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
            val ver = IntArray(2)
            if (!EGL14.eglInitialize(eglDisplay, ver, 0, ver, 1)) error("eglInitialize failed")
            val configAttribs = intArrayOf(
                EGL14.EGL_RED_SIZE, 8,
                EGL14.EGL_GREEN_SIZE, 8,
                EGL14.EGL_BLUE_SIZE, 8,
                EGL14.EGL_ALPHA_SIZE, 8,
                EGL14.EGL_RENDERABLE_TYPE, EGL14.EGL_OPENGL_ES2_BIT,
                EGL_RECORDABLE_ANDROID, 1,
                EGL14.EGL_NONE,
            )
            val configs = arrayOfNulls<EGLConfig>(1)
            val num = IntArray(1)
            if (!EGL14.eglChooseConfig(eglDisplay, configAttribs, 0, configs, 0, 1, num, 0) || num[0] == 0) {
                error("eglChooseConfig failed")
            }
            eglConfig = configs[0]
            eglContext = EGL14.eglCreateContext(
                eglDisplay, eglConfig, EGL14.EGL_NO_CONTEXT,
                intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 2, EGL14.EGL_NONE), 0,
            )
            pbuffer = EGL14.eglCreatePbufferSurface(
                eglDisplay, eglConfig,
                intArrayOf(EGL14.EGL_WIDTH, 1, EGL14.EGL_HEIGHT, 1, EGL14.EGL_NONE), 0,
            )
            if (!EGL14.eglMakeCurrent(eglDisplay, pbuffer, pbuffer, eglContext)) {
                error("eglMakeCurrent failed")
            }

            val ids = IntArray(1)
            GLES20.glGenTextures(1, ids, 0)
            inputTextureId = ids[0]
            GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, inputTextureId)
            GLES20.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES20.GL_TEXTURE_MIN_FILTER, GLES20.GL_LINEAR)
            GLES20.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES20.GL_TEXTURE_MAG_FILTER, GLES20.GL_LINEAR)
            GLES20.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES20.GL_TEXTURE_WRAP_S, GLES20.GL_CLAMP_TO_EDGE)
            GLES20.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES20.GL_TEXTURE_WRAP_T, GLES20.GL_CLAMP_TO_EDGE)

            program = buildProgram(VERTEX_SHADER, FRAGMENT_SHADER)
            if (program == 0) error("buildProgram failed")
            aPosition = GLES20.glGetAttribLocation(program, "aPosition")
            aTexCoord = GLES20.glGetAttribLocation(program, "aTexCoord")
            uTexMatrix = GLES20.glGetUniformLocation(program, "uTexMatrix")
            uTexel = GLES20.glGetUniformLocation(program, "uTexel")
            uEnabled = GLES20.glGetUniformLocation(program, "uEnabled")
            uSmooth = GLES20.glGetUniformLocation(program, "uSmooth")
            uBright = GLES20.glGetUniformLocation(program, "uBright")
            uClear = GLES20.glGetUniformLocation(program, "uClear")
            glReady = true
            return true
        } catch (e: Throwable) {
            Log.e(TAG, "GL init failed", e)
            onError?.invoke("GL 初始化失败：${e.message}")
            return false
        }
    }

    private fun buildProgram(vs: String, fs: String): Int {
        val vsh = compile(GLES20.GL_VERTEX_SHADER, vs) ?: return 0
        val fsh = compile(GLES20.GL_FRAGMENT_SHADER, fs) ?: return 0
        val p = GLES20.glCreateProgram()
        GLES20.glAttachShader(p, vsh)
        GLES20.glAttachShader(p, fsh)
        GLES20.glLinkProgram(p)
        val status = IntArray(1)
        GLES20.glGetProgramiv(p, GLES20.GL_LINK_STATUS, status, 0)
        GLES20.glDeleteShader(vsh)
        GLES20.glDeleteShader(fsh)
        if (status[0] == 0) {
            Log.e(TAG, "link failed: ${GLES20.glGetProgramInfoLog(p)}")
            GLES20.glDeleteProgram(p)
            return 0
        }
        return p
    }

    private fun compile(type: Int, src: String): Int? {
        val sh = GLES20.glCreateShader(type)
        GLES20.glShaderSource(sh, src)
        GLES20.glCompileShader(sh)
        val status = IntArray(1)
        GLES20.glGetShaderiv(sh, GLES20.GL_COMPILE_STATUS, status, 0)
        if (status[0] == 0) {
            Log.e(TAG, "compile failed: ${GLES20.glGetShaderInfoLog(sh)}")
            GLES20.glDeleteShader(sh)
            return null
        }
        return sh
    }

    companion object {
        private const val TAG = "CueLineBeautyGL"
        private const val EGL_RECORDABLE_ANDROID = 0x3142

        private val QUAD_VERTICES = floatArrayOf(
            -1f, -1f,
            1f, -1f,
            -1f, 1f,
            1f, 1f,
        )
        private val QUAD_TEX_COORDS = floatArrayOf(
            0f, 0f,
            1f, 0f,
            0f, 1f,
            1f, 1f,
        )

        private const val VERTEX_SHADER = """
            attribute vec4 aPosition;
            attribute vec4 aTexCoord;
            uniform mat4 uTexMatrix;
            varying vec2 vTexCoord;
            void main() {
                gl_Position = aPosition;
                vTexCoord = (uTexMatrix * aTexCoord).xy;
            }
        """

        private const val FRAGMENT_SHADER = """
            #extension GL_OES_EGL_image_external : require
            precision mediump float;
            varying vec2 vTexCoord;
            uniform samplerExternalOES sTexture;
            uniform vec2 uTexel;
            uniform float uEnabled;
            uniform float uSmooth;
            uniform float uBright;
            uniform float uClear;
            void main() {
                vec3 c = texture2D(sTexture, vTexCoord).rgb;
                if (uEnabled < 0.5) {
                    gl_FragColor = vec4(c, 1.0);
                    return;
                }
                vec2 dx = vec2(uTexel.x, 0.0);
                vec2 dy = vec2(0.0, uTexel.y);
                vec2 dg = vec2(uTexel.x, uTexel.y);
                vec3 blur = (
                    texture2D(sTexture, vTexCoord + dx).rgb +
                    texture2D(sTexture, vTexCoord - dx).rgb +
                    texture2D(sTexture, vTexCoord + dy).rgb +
                    texture2D(sTexture, vTexCoord - dy).rgb +
                    texture2D(sTexture, vTexCoord + dg).rgb +
                    texture2D(sTexture, vTexCoord - dg).rgb +
                    texture2D(sTexture, vTexCoord + vec2(dg.x, -dg.y)).rgb +
                    texture2D(sTexture, vTexCoord - vec2(dg.x, -dg.y)).rgb
                ) / 8.0;
                // 磨皮：原图与模糊按强度混合
                vec3 base = mix(c, blur, uSmooth * 0.75);
                // 清晰：原图与模糊之差做锐化（限制幅度防白边）
                vec3 detail = clamp(c - blur, vec3(-0.15), vec3(0.15));
                base += detail * (uClear * 1.6);
                // 美白：整体增益提亮
                base *= 1.0 + uBright * 0.30;
                gl_FragColor = vec4(clamp(base, 0.0, 1.0), 1.0);
            }
        """
    }
}

/** 最小 CameraEffect 子类：把 PREVIEW | VIDEO_CAPTURE | IMAGE_CAPTURE 三路都接到同一 SurfaceProcessor。 */
@Suppress("RestrictedApi")
class BeautyEffect(
    executor: Executor,
    processor: SurfaceProcessor,
    errorListener: Consumer<Throwable>,
) : androidx.camera.core.CameraEffect(
    androidx.camera.core.CameraEffect.PREVIEW or
        androidx.camera.core.CameraEffect.VIDEO_CAPTURE or
        androidx.camera.core.CameraEffect.IMAGE_CAPTURE,
    androidx.camera.core.CameraEffect.OUTPUT_OPTION_ONE_FOR_ALL_TARGETS,
    androidx.camera.core.CameraEffect.TRANSFORMATION_CAMERA_AND_SURFACE_ROTATION,
    executor,
    processor,
    errorListener,
)
