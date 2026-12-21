package app.jellyfincinema.jellyfin_cinema_mobile

import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory

internal class HdrTrialSurfaceFactory(private val messenger: BinaryMessenger) :
    PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, id: Int, args: Any?): PlatformView =
        HdrTrialSurface(context, messenger, id, (args as? Map<*, *>)?.get("pq") == true)
}

private object TrialSurfaceReferences {
    // Same helper/contract as MediaKit Android VideoOutput. Do not expose a Java
    // object hash, ANativeWindow* or SurfaceControl ID as a libmpv Android wid.
    private val methods by lazy {
        val type = Class.forName("com.alexmercerind.mediakitandroidhelper.MediaKitAndroidHelper")
        val acquire = type.getDeclaredMethod("newGlobalObjectRef", Any::class.java)
        val release = type.getDeclaredMethod("deleteGlobalObjectRef", Long::class.javaPrimitiveType!!)
        acquire.isAccessible = true
        release.isAccessible = true
        acquire to release
    }
    private val active = mutableSetOf<Long>()
    private val handler = Handler(Looper.getMainLooper())

    fun acquire(surface: Any): Long {
        // Bound retained references if a stopped engine cannot be confirmed.
        check(active.size < 8)
        val id = (methods.first.invoke(null, surface) as Number).toLong()
        check(id > 0 && active.add(id))
        return id
    }

    fun releaseAfterPlayerStops(id: Long) {
        // media_kit defers mpv_terminate_destroy after dispose. The Dart caller
        // has already stopped playback and detached wid before this handoff.
        handler.postDelayed({
            if (active.remove(id)) runCatching { methods.second.invoke(null, id) }
        }, 7000)
    }
}

private class HdrTrialSurface(
    context: Context,
    messenger: BinaryMessenger,
    id: Int,
    private val pq: Boolean,
) : PlatformView, SurfaceHolder.Callback {
    private val channel = MethodChannel(messenger, "app.jellyfincinema/hdr_native_surface/$id")
    private val view = SurfaceView(context).apply {
        keepScreenOn = true
        if (Build.VERSION.SDK_INT >= 34) {
            setSurfaceLifecycle(SurfaceView.SURFACE_LIFECYCLE_FOLLOWS_ATTACHMENT)
        }
    }
    private var reference = 0L
    private var destroyed = false
    private var lostLease = false
    private var pqBridge: SdrPqBridge? = null
    private var pqInput: android.view.Surface? = null
    private var pqShown = false
    private var pqFailed = false
    private var mpvPq: MpvPqRenderer? = null
    private var mpvReady: String? = null
    private var mpvFailed = false
    private var diagnoseMpv = false
    private var lastPqReply: Boolean? = null

    private fun startPq(holder: SurfaceHolder) {
        val display = view.display ?: return
        val frame = holder.surfaceFrame
        pqBridge = SdrPqBridge(holder.surface, display,
            onInput = { input ->
                if (!destroyed && !lostLease && !pqFailed) {
                    pqInput = input
                    // mpv renders an explicit BT.709 SDR intermediate.
                    pqBridge?.confirmSdr()
                }
            },
            onFirstPqFrame = { pqShown = true },
            onFailure = {
                pqFailed = true
                pqInput = null
                pqShown = false
                invalidateLease()
            },
            inputWidth = frame.width(), inputHeight = frame.height(),
        )
    }

    private fun closePq(done: (Result<Unit>) -> Unit = {}) {
        pqInput = null
        pqShown = false
        val bridge = pqBridge
        if (bridge == null) done(Result.success(Unit))
        else bridge.close { result ->
            if (result.isSuccess && pqBridge === bridge) pqBridge = null
            done(result)
        }
    }

    init {
        view.holder.addCallback(this)
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "acquire" -> {
                    val holder = view.holder
                    val frame = holder.surfaceFrame
                    if (destroyed || lostLease || !holder.surface.isValid ||
                        frame.width() <= 0 || frame.height() <= 0) {
                        result.success(null)
                    } else if (pq && pqFailed) {
                        result.error("pq_surface_unavailable", "No 10-bit PQ output", null)
                    } else if (pq && pqInput == null) {
                        if (pqBridge == null) startPq(holder)
                        result.success(null)
                    } else {
                        runCatching {
                            if (reference == 0L) reference = TrialSurfaceReferences.acquire(if (pq) requireNotNull(pqInput) else holder.surface)
                            mapOf("window" to reference, "width" to frame.width(), "height" to frame.height())
                        }.fold(
                            onSuccess = { result.success(it) },
                            onFailure = { result.error("surface_reference_unavailable", "Cannot attach native HDR trial surface", null) }
                        )
                    }
                }
                "acquireMpvPq" -> {
                    val params = call.arguments as? Map<*, *>
                    val handle = (params?.get("handle") as? Number)?.toLong()
                    val modes = (params?.get("modes") as? List<*>)?.filterIsInstance<String>()
                        ?.filter { it == "pq" || it == "hlg" || it == "sdr" }?.distinct()
                        ?: listOf("pq")
                    val gpuNext = params?.get("gpuNext") == true
                    val display = view.display
                    // Preserve all address bits, including Android's ARM64 heap tag.
                    if (destroyed || lostLease || mpvFailed || handle == null || handle == 0L) {
                        result.success(false)
                    } else if (mpvReady != null) {
                        result.success(mpvReady)
                    } else {
                        if (pq && mpvPq == null && display != null && view.holder.surface.isValid) {
                            diagnoseMpv = params?.get("diagnose") == true
                            mpvPq = MpvPqRenderer(handle, view.holder.surface, display, modes, gpuNext, diagnoseMpv,
                                ready = { mode -> mpvReady = mode; mpvFailed = mode == null },
                                shown = {
                                    pqShown = true
                                    if (diagnoseMpv) Log.i("CinemaMpvSurface", "first-swap callback received")
                                },
                                lost = {
                                    mpvFailed = true
                                    pqShown = false
                                    invalidateLease("renderer-exit")
                                },
                            )
                        }
                        result.success(null)
                    }
                }
                "releaseMpvPq" -> {
                    if (diagnoseMpv) Log.i("CinemaMpvSurface",
                        "release-requested submitted=${mpvPq?.submittedFrames}")
                    mpvReady = null
                    pqShown = false
                    lostLease = true
                    val renderer = mpvPq
                    if (renderer == null) result.success(null)
                    else renderer.close { closed ->
                        if (closed.isSuccess) {
                            mpvPq = null
                            if (destroyed) channel.setMethodCallHandler(null)
                            result.success(null)
                        } else result.error("mpv_surface_close_failed", "Unable to close the mpv EGL window", null)
                    }
                }
                "pqShown" -> {
                    val shown = pq && pqShown && !pqFailed && !mpvFailed && !lostLease
                    if (diagnoseMpv && lastPqReply != shown) {
                        lastPqReply = shown
                        Log.i("CinemaMpvSurface", "pqShown=$shown firstSwapCallback=$pqShown " +
                            "mpvFailed=$mpvFailed lostLease=$lostLease submitted=${mpvPq?.submittedFrames}")
                    }
                    result.success(shown)
                }
                "mpvFrameCount" -> result.success(mpvPq?.submittedFrames)
                "valid" -> result.success(!destroyed && !lostLease && reference != 0L && view.holder.surface.isValid)
                "release" -> {
                    val idToRelease = reference
                    reference = 0
                    lostLease = true
                    closePq { closed ->
                        if (idToRelease != 0L) TrialSurfaceReferences.releaseAfterPlayerStops(idToRelease)
                        if (destroyed) channel.setMethodCallHandler(null)
                        if (closed.isSuccess) result.success(null)
                        else result.error("pq_surface_close_failed", "Unable to close the PQ EGL window", null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun getView(): View = view
    override fun surfaceCreated(holder: SurfaceHolder) = Unit
    override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {
        if (reference != 0L && !lostLease && !destroyed && width > 0 && height > 0) {
            channel.invokeMethod("surfaceSize", mapOf("width" to width, "height" to height))
        }
    }

    private fun invalidateLease(reason: String = "pq-bridge-failed") {
        if ((reference != 0L || mpvPq != null) && !lostLease) {
            lostLease = true
            if (diagnoseMpv) Log.w("CinemaMpvSurface",
                "surface-lost reason=$reason submitted=${mpvPq?.submittedFrames}")
            channel.invokeMethod("surfaceLost", reason)
        }
    }

    override fun surfaceDestroyed(holder: SurfaceHolder) {
        invalidateLease("surface-destroyed")
        if (reference == 0L) closePq()
    }

    override fun dispose() {
        destroyed = true
        invalidateLease("view-disposed")
        view.holder.removeCallback(this)
        // Keep the channel alive while mpv is shutting down. An invalid
        // Surface is not a license to delete a global ref under the decoder.
        if (reference == 0L) {
            closePq()
            val renderer = mpvPq
            if (renderer == null) channel.setMethodCallHandler(null)
            else renderer.close { closed ->
                // Dart may still request release as part of route disposal.
                if (closed.isSuccess) mpvPq = null
            }
        }
    }
}
