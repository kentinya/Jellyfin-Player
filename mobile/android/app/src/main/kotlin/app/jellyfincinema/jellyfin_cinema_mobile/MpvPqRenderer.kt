package app.jellyfincinema.jellyfin_cinema_mobile

import android.opengl.EGL14
import android.opengl.EGLExt
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import android.view.Choreographer
import android.view.Display
import android.view.Surface
import java.util.concurrent.atomic.AtomicBoolean

/** libmpv renders straight to the verified 10-bit PQ EGL window framebuffer. */
internal class MpvPqRenderer(
    private val player: Long,
    private val output: Surface,
    private val display: Display,
    private val candidates: List<String>,
    private val gpuNext: Boolean,
    private val diagnostic: Boolean,
    private val ready: (String?) -> Unit,
    private val shown: () -> Unit,
    private val lost: () -> Unit,
) {
    private val main = Handler(Looper.getMainLooper())
    private val thread = HandlerThread("CinemaMpvPq").apply { start() }
    private val worker = Handler(thread.looper)
    private val closing = AtomicBoolean(false)
    @Volatile private var closeResult: Result<Unit>? = null
    private val afterClose = mutableListOf<(Result<Unit>) -> Unit>()
    private var egl = EGL14.EGL_NO_DISPLAY
    private var gl = EGL14.EGL_NO_CONTEXT
    private var window = EGL14.EGL_NO_SURFACE
    private var render = 0L
    private var events = 0L
    private var first = true
    @Volatile var submittedFrames = 0
        private set
    private var transfer = "sdr"
    private var bitDepth = 8
    private val size = IntArray(2)
    private var canTimestamp = false
    private var hasEglTimestamp = false
    // Use the EGL worker's Looper so a slow swap cannot queue up more ticks.
    private var choreographer: Choreographer? = null
    private var lastVsyncAtMs = 0L
    private var usingWatchdog = false
    private val frameCallback = object : Choreographer.FrameCallback {
        override fun doFrame(frameTimeNanos: Long) {
            lastVsyncAtMs = SystemClock.uptimeMillis()
            if (usingWatchdog) {
                usingWatchdog = false
                if (diagnostic) Log.i("CinemaMpvSurface", "vsync-resumed")
            }
            if (tick(frameTimeNanos) && !closing.get()) choreographer?.postFrameCallback(this)
            else stopFrameScheduling()
        }
    }
    private val frameWatchdog = object : Runnable {
        override fun run() {
            if (closing.get() || choreographer == null) return
            val silenceMs = SystemClock.uptimeMillis() - lastVsyncAtMs
            if (silenceMs >= FRAME_WATCHDOG_INTERVAL_MS) {
                if (!usingWatchdog) {
                    usingWatchdog = true
                    if (diagnostic) Log.w("CinemaMpvSurface", "vsync-stalled elapsed=${silenceMs}ms")
                }
                // Leave the pending frame callback in place so normal pacing can resume.
                if (!tick()) {
                    stopFrameScheduling()
                    return
                }
            }
            if (!closing.get()) worker.postDelayed(this, FRAME_WATCHDOG_INTERVAL_MS)
        }
    }

    private fun stopFrameScheduling() {
        worker.removeCallbacks(frameWatchdog)
        choreographer?.removeFrameCallback(frameCallback)
        choreographer = null
    }

    private external fun createRender(player: Long, gpuNext: Boolean): Long
    private external fun pollFrame(render: Long, player: Long): Long
    private external fun drawRender(
        render: Long, width: Int, height: Int, bitDepth: Int, timestamped: Boolean,
    ): Int
    private external fun reportSwap(render: Long)
    private external fun freeRender(render: Long)
    private external fun createEventClient(player: Long): Long
    private external fun logPlaybackEvents(handle: Long)
    private external fun freeEventClient(handle: Long)

    init {
        worker.post {
            val started = !closing.get() && runCatching { start() }.onFailure {
                if (diagnostic) Log.w("CinemaMpvSurface",
                    "renderer-init-failed type=${it.javaClass.simpleName} eglError=${EGL14.eglGetError()}")
            }.isSuccess
            main.post { if (!closing.get()) ready(if (started) transfer else null) }
            if (started && !closing.get()) {
                val scheduler = Choreographer.getInstance()
                choreographer = scheduler
                lastVsyncAtMs = SystemClock.uptimeMillis()
                scheduler.postFrameCallback(frameCallback)
                worker.postDelayed(frameWatchdog, FRAME_WATCHDOG_INTERVAL_MS)
            }
        }
    }

    private fun start() {
        check(libraryAvailable && display.isValid)
        egl = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
        check(egl != EGL14.EGL_NO_DISPLAY && EGL14.eglInitialize(egl, null, 0, null, 0))
        val picked = candidates.firstNotNullOfOrNull { mode ->
            if (!displaySupports(mode)) null
            else SdrPqSurface.create(egl, output, mode)?.let { mode to it }
        }
        val (mode, target) = requireNotNull(picked)
        transfer = mode
        bitDepth = target.bits
        window = target.surface
        gl = EGL14.eglCreateContext(egl, target.config, EGL14.EGL_NO_CONTEXT,
            intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 3, EGL14.EGL_NONE), 0)
        check(gl != EGL14.EGL_NO_CONTEXT && EGL14.eglMakeCurrent(egl, window, window, gl))
        check(SdrPqSurface.verifyBound(egl, gl, target))
        canTimestamp = EGL14.eglQueryString(egl, EGL14.EGL_EXTENSIONS)
            ?.split(' ')?.contains("EGL_ANDROID_presentation_time") == true
        render = createRender(player, gpuNext)
        check(render != 0L)
        if (diagnostic) {
            events = createEventClient(player)
            if (events == 0L) Log.w("CinemaMpvSurface", "libmpv event client unavailable")
        }
    }

    @Suppress("DEPRECATION")
    private fun displaySupports(mode: String): Boolean {
        if (!display.isValid) return false
        if (mode == "sdr") return true
        if (Build.VERSION.SDK_INT < 24) return false
        val type = if (mode == "hlg") Display.HdrCapabilities.HDR_TYPE_HLG
            else Display.HdrCapabilities.HDR_TYPE_HDR10
        return display.hdrCapabilities?.supportedHdrTypes?.contains(type) == true
    }

    private fun setFrameTimestamp(targetNanos: Long): Boolean {
        if (targetNanos > 0) {
            if (EGLExt.eglPresentationTimeANDROID(egl, window, targetNanos)) {
                hasEglTimestamp = true
                return true
            }
            val error = EGL14.eglGetError()
            if (diagnostic) Log.w("CinemaMpvSurface", "egl-presentation-time-failed error=$error")
            canTimestamp = false
        }
        // Override a previous deadline with a timestamp already due; EGL state can persist.
        if (hasEglTimestamp) {
            hasEglTimestamp = !EGLExt.eglPresentationTimeANDROID(egl, window, 0L)
            if (hasEglTimestamp) EGL14.eglGetError()
        }
        return false
    }

    @Suppress("DEPRECATION")
    private fun tick(frameTimeNanos: Long? = null): Boolean {
        if (closing.get()) return false
        if (events != 0L) logPlaybackEvents(events)
        var stage = "surface-validity"
        val ok = runCatching {
            check(output.isValid && displaySupports(transfer))
            stage = "eglQuerySurface"
            check(EGL14.eglQuerySurface(egl, window, EGL14.EGL_WIDTH, size, 0) &&
                EGL14.eglQuerySurface(egl, window, EGL14.EGL_HEIGHT, size, 1))
            if (size[0] <= 0 || size[1] <= 0) return@runCatching
            stage = "mpv-frame-info"
            val targetNanos = pollFrame(render, if (canTimestamp && frameTimeNanos != null) player else 0L)
            if (targetNanos < 0) return@runCatching
            var presentationNanos = 0L
            if (frameTimeNanos != null && targetNanos > 0 && targetNanos > System.nanoTime()) {
                val refreshHz = display.refreshRate.toDouble()
                if (refreshHz.isFinite() && refreshHz > 0) {
                    // Queue at most two refresh periods ahead, leaving time for GPU work
                    // and composition. Re-poll mpv on the next VSync instead of caching a frame.
                    val renderLeadNanos = (2_000_000_000.0 / refreshHz).toLong()
                    if (targetNanos - frameTimeNanos > renderLeadNanos) return@runCatching
                    presentationNanos = targetNanos
                }
            }
            stage = "egl-presentation-time"
            val timestamped = setFrameTimestamp(presentationNanos)
            stage = "mpv-render"
            check(drawRender(render, size[0], size[1], bitDepth, timestamped) >= 0)
            stage = "eglSwapBuffers"
            check(EGL14.eglSwapBuffers(egl, window))
            // Acknowledge buffer submission, not actual display presentation.
            stage = "mpv-report-swap"
            reportSwap(render)
            submittedFrames++
            if (first) {
                first = false
                if (diagnostic) Log.i("CinemaMpvSurface",
                    "first-swap output=$transfer bits=$bitDepth window=${size[0]}x${size[1]}")
                main.post { if (!closing.get()) shown() }
            }
        }.onFailure {
            if (diagnostic) Log.w("CinemaMpvSurface",
                "renderer-exit stage=$stage type=${it.javaClass.simpleName} " +
                    "eglError=${EGL14.eglGetError()} submitted=$submittedFrames")
        }.isSuccess
        if (!ok) main.post { if (!closing.get()) lost() }
        return ok
    }

    // Caller awaits this before allowing media_kit to destroy mpv.
    fun close(done: (Result<Unit>) -> Unit) {
        closeResult?.let { done(it); return }
        afterClose.add(done)
        if (!closing.compareAndSet(false, true)) return
        worker.post {
            val result = runCatching {
                stopFrameScheduling()
                if (events != 0L) {
                    logPlaybackEvents(events)
                    freeEventClient(events)
                    events = 0L
                }
                if (render != 0L) freeRender(render)
                if (egl != EGL14.EGL_NO_DISPLAY) {
                    val detached = EGL14.eglMakeCurrent(egl, EGL14.EGL_NO_SURFACE,
                        EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT)
                    val surfaceClosed = window == EGL14.EGL_NO_SURFACE || EGL14.eglDestroySurface(egl, window)
                    val contextClosed = gl == EGL14.EGL_NO_CONTEXT || EGL14.eglDestroyContext(egl, gl)
                    val threadReleased = EGL14.eglReleaseThread()
                    check(detached && surfaceClosed && contextClosed && threadReleased)
                }
            }.onFailure { Log.w("CinemaMpvSurface", "EGL teardown failed", it) }
            main.post {
                closeResult = result
                afterClose.toList().also { afterClose.clear() }.forEach { it(result) }
            }
            thread.quitSafely()
        }
    }

    private companion object {
        const val FRAME_WATCHDOG_INTERVAL_MS = 500L
        val libraryAvailable by lazy {
            runCatching { System.loadLibrary("cinema_mpv_pq") }.isSuccess
        }
    }
}
