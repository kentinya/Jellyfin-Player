package app.jellyfincinema.jellyfin_cinema_mobile

import android.opengl.EGL14
import android.opengl.EGLConfig
import android.opengl.EGLContext
import android.opengl.EGLDisplay
import android.opengl.EGLSurface
import android.opengl.GLES30
import android.view.Surface

/**
 * Window target for the libmpv render API. Call on the render thread with
 * an initialized EGL display. Null means the requested output is unavailable.
 * The caller must independently check display HDR10 support and native layer
 * composition before reporting physical screen output.
 */
internal object SdrPqSurface {
    private const val EGL_GL_COLORSPACE = 0x309D
    private const val EGL_BT2020_PQ = 0x3340
    private const val EGL_BT2020_HLG = 0x3540
    private const val ES3_RENDERABLE = 0x40

    data class Target(val config: EGLConfig, val surface: EGLSurface, val bits: Int)

    fun create(display: EGLDisplay, output: Surface, transfer: String): Target? {
        val extensions = EGL14.eglQueryString(display, EGL14.EGL_EXTENSIONS)
            ?.split(' ')?.toSet() ?: return null
        if (!output.isValid) return null
        val color = when (transfer) {
            "pq" -> EGL_BT2020_PQ
            "hlg" -> EGL_BT2020_HLG
            else -> 0
        }
        if (color != 0 && !extensions.containsAll(setOf(
                "EGL_KHR_gl_colorspace", "EGL_EXT_gl_colorspace_bt2020_$transfer",
            ))) return null
        val bits = if (color == 0) 8 else 10
        val alpha = if (bits == 10) 2 else 8
        val attributes = intArrayOf(
            EGL14.EGL_SURFACE_TYPE, EGL14.EGL_WINDOW_BIT,
            EGL14.EGL_RENDERABLE_TYPE, ES3_RENDERABLE,
            EGL14.EGL_RED_SIZE, bits, EGL14.EGL_GREEN_SIZE, bits,
            EGL14.EGL_BLUE_SIZE, bits, EGL14.EGL_ALPHA_SIZE, alpha,
            EGL14.EGL_NONE,
        )
        val configs = arrayOfNulls<EGLConfig>(64)
        val count = IntArray(1)
        if (!EGL14.eglChooseConfig(display, attributes, 0, configs, 0, configs.size, count, 0)) return null
        val value = IntArray(1)
        val config = configs.take(count[0].coerceIn(0, configs.size)).filterNotNull().firstOrNull { c ->
            listOf(EGL14.EGL_RED_SIZE, EGL14.EGL_GREEN_SIZE, EGL14.EGL_BLUE_SIZE).all { attr ->
                EGL14.eglGetConfigAttrib(display, c, attr, value, 0) && value[0] == bits
            }
        } ?: return null
        val target = EGL14.eglCreateWindowSurface(display, config, output,
            if (color == 0) intArrayOf(EGL14.EGL_NONE)
            else intArrayOf(EGL_GL_COLORSPACE, color, EGL14.EGL_NONE), 0)
        if (target == EGL14.EGL_NO_SURFACE) return null
        if (color != 0 && (!EGL14.eglQuerySurface(display, target, EGL_GL_COLORSPACE, value, 0) ||
            value[0] != color)) {
            EGL14.eglDestroySurface(display, target)
            return null
        }
        return Target(config, target, bits)
    }

    /** Only call once the paired ES3 context is current on the output. */
    fun verifyBound(display: EGLDisplay, context: EGLContext, target: Target): Boolean {
        if (EGL14.eglGetCurrentDisplay() != display ||
            EGL14.eglGetCurrentContext() != context ||
            EGL14.eglGetCurrentSurface(EGL14.EGL_DRAW) != target.surface) return false
        val value = IntArray(1)
        GLES30.glBindFramebuffer(GLES30.GL_FRAMEBUFFER, 0)
        val channels = intArrayOf(GLES30.GL_RED_BITS, GLES30.GL_GREEN_BITS, GLES30.GL_BLUE_BITS)
        fun hasDepth(bits: Int): Boolean = channels.all { channel ->
            GLES30.glGetIntegerv(channel, value, 0)
            GLES30.glGetError() == GLES30.GL_NO_ERROR && value[0] == bits
        }
        if (hasDepth(target.bits)) return true
        // Some Mali drivers expose an 8-bit buffer until the first swap on
        // a 10-bit EGL window. Prime it before the video renderer is attached
        // so this black buffer cannot count as a submitted video frame.
        if (target.bits != 10 || !hasDepth(8)) return false
        GLES30.glClearColor(0f, 0f, 0f, 1f)
        GLES30.glClear(GLES30.GL_COLOR_BUFFER_BIT)
        return GLES30.glGetError() == GLES30.GL_NO_ERROR &&
            EGL14.eglSwapBuffers(display, target.surface) && hasDepth(target.bits)
    }
}
