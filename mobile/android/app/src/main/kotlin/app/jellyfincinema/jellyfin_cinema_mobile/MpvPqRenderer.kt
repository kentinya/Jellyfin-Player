package app.jellyfincinema.jellyfin_cinema_mobile

import android.opengl.EGL14
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.view.Display
import android.view.Surface
import java.util.concurrent.atomic.AtomicBoolean

/** libmpv renders straight to the verified 10-bit PQ EGL window framebuffer. */
internal class MpvPqRenderer(
    private val player: Long,
    private val output: Surface,
    private val display: Display,
    private val ready: (Boolean) -> Unit,
    private val shown: () -> Unit,
    private val lost: () -> Unit,
) {
    private val main = Handler(Looper.getMainLooper())
    private val thread = HandlerThread("CinemaMpvPq").apply { start() }
    private val worker = Handler(thread.looper)
    private val closing = AtomicBoolean(false)
    private var closed = false
    private val afterClose = mutableListOf<() -> Unit>()
    private var egl = EGL14.EGL_NO_DISPLAY
    private var gl = EGL14.EGL_NO_CONTEXT
    private var window = EGL14.EGL_NO_SURFACE
    private var render = 0L
    private var first = true

    private external fun createRender(player: Long): Long
    private external fun drawRender(render: Long, width: Int, height: Int): Int
    private external fun freeRender(render: Long)

    init {
        worker.post {
            val started = !closing.get() && runCatching { start() }.isSuccess
            main.post { if (!closing.get()) ready(started) }
            if (started) tick()
        }
    }

    private fun start() {
        check(libraryAvailable && hdrDisplay())
        egl = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
        check(egl != EGL14.EGL_NO_DISPLAY && EGL14.eglInitialize(egl, null, 0, null, 0))
        val target = requireNotNull(SdrPqSurface.create(egl, output))
        window = target.surface
        gl = EGL14.eglCreateContext(egl, target.config, EGL14.EGL_NO_CONTEXT,
            intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 3, EGL14.EGL_NONE), 0)
        check(gl != EGL14.EGL_NO_CONTEXT && EGL14.eglMakeCurrent(egl, window, window, gl))
        check(SdrPqSurface.verifyBound(egl, gl, target))
        render = createRender(player)
        check(render != 0L)
    }

    @Suppress("DEPRECATION")
    private fun hdrDisplay() = Build.VERSION.SDK_INT >= 24 && display.isValid &&
        display.hdrCapabilities?.supportedHdrTypes?.contains(Display.HdrCapabilities.HDR_TYPE_HDR10) == true

    private val size = IntArray(2)
    private fun tick() {
        if (closing.get()) return
        val ok = runCatching {
            check(output.isValid && hdrDisplay())
            check(EGL14.eglQuerySurface(egl, window, EGL14.EGL_WIDTH, size, 0) &&
                EGL14.eglQuerySurface(egl, window, EGL14.EGL_HEIGHT, size, 1))
            if (size[0] > 0 && size[1] > 0) {
                val draw = drawRender(render, size[0], size[1])
                check(draw >= 0)
                if (draw == 1) {
                    check(EGL14.eglSwapBuffers(egl, window))
                    if (first) {
                        first = false
                        main.post { if (!closing.get()) shown() }
                    }
                }
            }
        }.isSuccess
        if (ok) worker.postDelayed({ tick() }, 10)
        else main.post { if (!closing.get()) lost() }
    }

    // Caller awaits this before allowing media_kit to destroy mpv.
    fun close(done: () -> Unit = {}) {
        if (closed) { done(); return }
        afterClose.add(done)
        if (!closing.compareAndSet(false, true)) return
        worker.post {
            try {
                if (render != 0L) freeRender(render)
                if (egl != EGL14.EGL_NO_DISPLAY) {
                    EGL14.eglMakeCurrent(egl, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT)
                    if (window != EGL14.EGL_NO_SURFACE) EGL14.eglDestroySurface(egl, window)
                    if (gl != EGL14.EGL_NO_CONTEXT) EGL14.eglDestroyContext(egl, gl)
                    EGL14.eglReleaseThread()
                }
            } finally {
                main.post {
                    closed = true
                    afterClose.toList().also { afterClose.clear() }.forEach { it() }
                }
                thread.quitSafely()
            }
        }
    }

    private companion object {
        val libraryAvailable by lazy {
            runCatching { System.loadLibrary("cinema_mpv_pq") }.isSuccess
        }
    }
}
