package app.jellyfincinema.jellyfin_cinema_mobile

import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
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
        HdrTrialSurface(context, messenger, id)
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
    id: Int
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
                    } else {
                        runCatching {
                            if (reference == 0L) reference = TrialSurfaceReferences.acquire(holder.surface)
                            mapOf("window" to reference, "width" to frame.width(), "height" to frame.height())
                        }.fold(
                            onSuccess = { result.success(it) },
                            onFailure = { result.error("surface_reference_unavailable", "Cannot attach native HDR trial surface", null) }
                        )
                    }
                }
                "valid" -> result.success(!destroyed && !lostLease && reference != 0L && view.holder.surface.isValid)
                "release" -> {
                    val idToRelease = reference
                    reference = 0
                    lostLease = true
                    if (idToRelease != 0L) TrialSurfaceReferences.releaseAfterPlayerStops(idToRelease)
                    if (destroyed) channel.setMethodCallHandler(null)
                    result.success(null)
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

    private fun invalidateLease() {
        if (reference != 0L && !lostLease) {
            lostLease = true
            channel.invokeMethod("surfaceLost", null)
        }
    }

    override fun surfaceDestroyed(holder: SurfaceHolder) = invalidateLease()

    override fun dispose() {
        destroyed = true
        invalidateLease()
        view.holder.removeCallback(this)
        // Keep the channel alive while mpv is shutting down. An invalid
        // Surface is not a license to delete a global ref under the decoder.
        if (reference == 0L) channel.setMethodCallHandler(null)
    }
}
