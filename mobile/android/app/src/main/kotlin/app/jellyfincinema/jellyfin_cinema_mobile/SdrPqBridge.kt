package app.jellyfincinema.jellyfin_cinema_mobile

import android.graphics.SurfaceTexture
import android.opengl.EGL14
import android.opengl.EGLExt
import android.opengl.GLES11Ext
import android.opengl.GLES30
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.util.Log
import android.view.Display
import android.view.Surface
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Experimental opt-in producer. A holder resize/destruction, new source, or
 * display move must clear the player's input and close/recreate this bridge.
 * The holder output is borrowed; the decoder input belongs to this bridge.
 * Caller must accept only decoder output proven SDR BT.709, never HDR input.
 */
internal class SdrPqBridge(
    private val output: Surface,
    private val display: Display,
    private val onInput: (Surface) -> Unit,
    private val onFirstPqFrame: () -> Unit,
    private val onFailure: () -> Unit,
    private val pictureProcessing: Boolean = false,
    private val inputWidth: Int = 0,
    private val inputHeight: Int = 0,
) : AutoCloseable {
    private val main = Handler(Looper.getMainLooper())
    private val thread = HandlerThread("CinemaSdrToPq").apply { start() }
    private val worker = Handler(thread.looper)
    private val closing = AtomicBoolean(false)
    private val confirmedSdr = AtomicBoolean(false)
    private var releaseResult: Result<Unit>? = null
    private val afterRelease = mutableListOf<(Result<Unit>) -> Unit>()
    private var egl = EGL14.EGL_NO_DISPLAY
    private var context = EGL14.EGL_NO_CONTEXT
    private var target = EGL14.EGL_NO_SURFACE
    private var texture: SurfaceTexture? = null
    private var decoder: Surface? = null
    private var textureId = 0
    private var program = 0
    private var transform = -1
    private val matrix = FloatArray(16)
    private var first = true

    init {
        if (!allowsHdr10()) fail() else worker.post {
            if (!closing.get()) runCatching { start() }.onFailure { fail() }
        }
    }

    @Suppress("DEPRECATION")
    private fun allowsHdr10(): Boolean = Build.VERSION.SDK_INT >= 24 && display.isValid &&
        display.hdrCapabilities?.supportedHdrTypes
            ?.contains(Display.HdrCapabilities.HDR_TYPE_HDR10) == true

    private fun shader(type: Int, source: String): Int {
        val id = GLES30.glCreateShader(type)
        check(id != 0)
        GLES30.glShaderSource(id, source)
        GLES30.glCompileShader(id)
        val status = IntArray(1)
        GLES30.glGetShaderiv(id, GLES30.GL_COMPILE_STATUS, status, 0)
        if (status[0] != GLES30.GL_TRUE) {
            GLES30.glDeleteShader(id)
            error("PQ shader rejected")
        }
        return id
    }

    private fun start() {
        egl = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
        check(egl != EGL14.EGL_NO_DISPLAY)
        val version = IntArray(2)
        check(EGL14.eglInitialize(egl, version, 0, version, 1))
        val spec = SdrPqSurface.create(egl, output) ?: error("No 10-bit PQ EGL surface")
        target = spec.surface
        context = EGL14.eglCreateContext(egl, spec.config, EGL14.EGL_NO_CONTEXT,
            intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 3, EGL14.EGL_NONE), 0)
        check(context != EGL14.EGL_NO_CONTEXT &&
            EGL14.eglMakeCurrent(egl, target, target, context))
        check(SdrPqSurface.verifyBound(egl, context, spec))
        check(GLES30.glGetString(GLES30.GL_EXTENSIONS)
            ?.split(' ')?.contains("GL_OES_EGL_image_external_essl3") == true)
        val vs = shader(GLES30.GL_VERTEX_SHADER, VERTEX)
        try {
            val fs = shader(GLES30.GL_FRAGMENT_SHADER, FRAGMENT)
            try {
                program = GLES30.glCreateProgram()
                GLES30.glAttachShader(program, vs)
                GLES30.glAttachShader(program, fs)
                GLES30.glLinkProgram(program)
                val status = IntArray(1)
                GLES30.glGetProgramiv(program, GLES30.GL_LINK_STATUS, status, 0)
                check(status[0] == GLES30.GL_TRUE)
            } finally { GLES30.glDeleteShader(fs) }
        } finally { GLES30.glDeleteShader(vs) }
        GLES30.glUseProgram(program)
        transform = GLES30.glGetUniformLocation(program, "uTextureTransform")
        val source = GLES30.glGetUniformLocation(program, "uDecodedSdr")
        check(transform >= 0 && source >= 0)
        GLES30.glUniform1i(source, 0)
        GLES30.glUniform1i(GLES30.glGetUniformLocation(program, "uPictureProcessing"),
            if (pictureProcessing) 1 else 0)
        val ids = IntArray(1)
        GLES30.glGenTextures(1, ids, 0)
        textureId = ids[0]
        val tex = GLES11Ext.GL_TEXTURE_EXTERNAL_OES
        GLES30.glActiveTexture(GLES30.GL_TEXTURE0)
        GLES30.glBindTexture(tex, textureId)
        GLES30.glTexParameteri(tex, GLES30.GL_TEXTURE_MIN_FILTER, GLES30.GL_LINEAR)
        GLES30.glTexParameteri(tex, GLES30.GL_TEXTURE_MAG_FILTER, GLES30.GL_LINEAR)
        GLES30.glTexParameteri(tex, GLES30.GL_TEXTURE_WRAP_S, GLES30.GL_CLAMP_TO_EDGE)
        GLES30.glTexParameteri(tex, GLES30.GL_TEXTURE_WRAP_T, GLES30.GL_CLAMP_TO_EDGE)
        check(textureId != 0 && GLES30.glGetError() == GLES30.GL_NO_ERROR)
        val input = SurfaceTexture(textureId)
        texture = input
        if (inputWidth > 0 && inputHeight > 0) input.setDefaultBufferSize(inputWidth, inputHeight)
        val surface = Surface(input)
        decoder = surface
        input.setOnFrameAvailableListener({
            if (!closing.get()) runCatching { draw(it) }.onFailure { fail() }
        }, worker)
        main.post { if (!closing.get()) onInput(surface) }
    }

    /** Called after Media3 verifies the decoder stream as SDR BT.709. On
     * format change the host must close the bridge before accepting new frames. */
    fun confirmSdr() {
        if (!closing.get()) confirmedSdr.set(true)
    }

    fun revokeSdr() { confirmedSdr.set(false) }

    private fun draw(input: SurfaceTexture) {
        check(output.isValid && allowsHdr10())
        input.updateTexImage()
        // Consume pre-confirmation buffers so they cannot backpressure decode;
        // never draw them or submit a PQ frame before metadata verification.
        if (!confirmedSdr.get()) return
        input.getTransformMatrix(matrix)
        val size = IntArray(2)
        check(EGL14.eglQuerySurface(egl, target, EGL14.EGL_WIDTH, size, 0) &&
            EGL14.eglQuerySurface(egl, target, EGL14.EGL_HEIGHT, size, 1) &&
            size[0] > 0 && size[1] > 0)
        GLES30.glViewport(0, 0, size[0], size[1])
        GLES30.glUniformMatrix4fv(transform, 1, false, matrix, 0)
        GLES30.glDrawArrays(GLES30.GL_TRIANGLES, 0, 3)
        check(GLES30.glGetError() == GLES30.GL_NO_ERROR)
        if (input.timestamp > 0) {
            check(EGLExt.eglPresentationTimeANDROID(egl, target, input.timestamp))
        }
        check(EGL14.eglSwapBuffers(egl, target))
        if (first) {
            first = false
            main.post { if (!closing.get()) onFirstPqFrame() }
        }
    }

    private fun fail() {
        if (!closing.compareAndSet(false, true)) return
        // Clear Media3's video surface synchronously in the callback before
        // freeing the producer. The output holder surface is never released here.
        main.post {
            try { onFailure() } finally { worker.post { release() } }
        }
    }

    override fun close() = close { }

    fun close(done: (Result<Unit>) -> Unit) {
        releaseResult?.let { done(it); return }
        afterRelease.add(done)
        if (closing.compareAndSet(false, true)) worker.post { release() }
    }

    private fun release() {
        val result = runCatching {
            texture?.setOnFrameAvailableListener(null)
            decoder?.release()
            texture?.release()
            if (program != 0) GLES30.glDeleteProgram(program)
            if (textureId != 0) GLES30.glDeleteTextures(1, intArrayOf(textureId), 0)
            if (egl != EGL14.EGL_NO_DISPLAY) {
                val detached = EGL14.eglMakeCurrent(egl, EGL14.EGL_NO_SURFACE,
                    EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT)
                val surfaceClosed = target == EGL14.EGL_NO_SURFACE || EGL14.eglDestroySurface(egl, target)
                val contextClosed = context == EGL14.EGL_NO_CONTEXT || EGL14.eglDestroyContext(egl, context)
                // EGL_DEFAULT_DISPLAY is process-shared with Flutter.
                val threadReleased = EGL14.eglReleaseThread()
                check(detached && surfaceClosed && contextClosed && threadReleased)
            }
        }.onFailure { Log.w("CinemaSdrToPq", "EGL teardown failed", it) }
        main.post {
            releaseResult = result
            afterRelease.toList().also { afterRelease.clear() }.forEach { it(result) }
        }
        thread.quitSafely()
    }

    private companion object {
        const val VERTEX = """#version 300 es
uniform mat4 uTextureTransform;
out vec2 vUv;
void main() {
    vec2 q = vec2((gl_VertexID << 1) & 2, gl_VertexID & 2);
    gl_Position = vec4(q * 2.0 - 1.0, 0.0, 1.0);
    vUv = (uTextureTransform * vec4(q, 0.0, 1.0)).xy;
}
"""
        const val FRAGMENT = """#version 300 es
#extension GL_OES_EGL_image_external_essl3 : require
precision highp float;
uniform samplerExternalOES uDecodedSdr;
uniform bool uPictureProcessing;
in vec2 vUv;
out vec4 outColor;

// Contract: texture samples are SDR nonlinear Rec.709 RGB at full range after
// decoder YCbCr-to-RGB conversion. Not valid for HLG/PQ or linear RGB input.
vec3 st2084(vec3 nits) {
    const float m1 = 2610.0/16384.0;
    const float m2 = 2523.0/32.0;
    const float c1 = 3424.0/4096.0;
    const float c2 = 2413.0/128.0;
    const float c3 = 2392.0/128.0;
    vec3 y = pow(clamp(nits / 10000.0, 0.0, 1.0), vec3(m1));
    return pow((c1 + c2*y)/(1.0+c3*y), vec3(m2));
}

void main() {
    vec3 sampleRgb = texture(uDecodedSdr, vUv).rgb;
    if (uPictureProcessing) {
        vec2 dx = dFdx(vUv);
        vec2 dy = dFdy(vUv);
        vec3 nearby = (texture(uDecodedSdr, vUv + dx).rgb
            + texture(uDecodedSdr, vUv - dx).rgb
            + texture(uDecodedSdr, vUv + dy).rgb
            + texture(uDecodedSdr, vUv - dy).rgb) * 0.25;
        sampleRgb += clamp((sampleRgb - nearby) * 0.16, -0.035, 0.035);
    }
    vec3 rgb709 = pow(clamp(sampleRgb, 0.0, 1.0), vec3(2.4));
    // Rec.709 → Rec.2020, linear, D65. GLSL mat3 arguments are columns.
    const mat3 gamut = mat3(
        0.627404, 0.069097, 0.016391,
        0.329283, 0.919540, 0.088013,
        0.043313, 0.011362, 0.895595);
    vec3 rgb2020 = gamut * rgb709;
    float y = dot(rgb2020, vec3(0.2627, 0.6780, 0.0593));
    // Lift diffuse white to 203 nit and expand only bright luminance towards
    // a 400 nit ceiling; use a shared gain rather than changing hue.
    float shoulder = smoothstep(0.65, 1.0, y);
    vec3 nits = rgb2020 * mix(203.0, 400.0, shoulder);
    outColor = vec4(st2084(nits), 1.0);
}
"""
    }
}
