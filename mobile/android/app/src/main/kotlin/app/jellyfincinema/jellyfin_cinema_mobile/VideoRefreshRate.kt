package app.jellyfincinema.jellyfin_cinema_mobile

import android.app.Activity
import android.hardware.display.DisplayManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.Display
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Window-scoped display preference. Does not change the renderer's VSync clock. */
internal class VideoRefreshRate(
    private val activity: Activity,
    messenger: BinaryMessenger,
) {
    private val channel = MethodChannel(messenger, "app.jellyfincinema/video_refresh_rate")
    private val displays = activity.getSystemService(DisplayManager::class.java)
    private var started = false
    private var fps: Double? = null
    private val displayListener = object : DisplayManager.DisplayListener {
        override fun onDisplayAdded(id: Int) = onDisplayChanged(id)
        override fun onDisplayRemoved(id: Int) = onDisplayChanged(id)
        override fun onDisplayChanged(id: Int) {
            if (id == activity.window.decorView.display?.displayId || id == request?.displayId) {
                windowModeChanged()
            }
        }
    }
    private data class Request(
        val displayId: Int,
        val baseline: Display.Mode,
        val previousPreference: Int,
        val target: Display.Mode,
    )
    private var request: Request? = null

    val requestedHz: Double?
        get() = request?.takeIf {
            activity.window.decorView.display?.displayId == it.displayId &&
                activity.window.attributes.preferredDisplayModeId == it.target.modeId
        }?.target?.refreshRate?.toDouble()

    init {
        channel.setMethodCallHandler { call, result ->
            if (call.method != "setRate") {
                result.notImplemented()
            } else {
                setRate((call.arguments as? Number)?.toDouble())
                result.success(null)
            }
        }
    }

    fun onStart() {
        started = true
    }

    fun onStop() {
        started = false
        setRate(null)
    }

    private fun clear() {
        val previous = request ?: return
        val attrs = activity.window.attributes
        if (attrs.preferredDisplayModeId == previous.target.modeId) {
            attrs.preferredDisplayModeId = previous.previousPreference
            activity.window.attributes = attrs
        }
        request = null
    }

    fun dispose() {
        onStop()
        channel.setMethodCallHandler(null)
    }

    private fun setRate(rate: Double?) {
        val next = rate?.takeIf { started && it.isFinite() && it in 1.0..1000.0 }
        if (fps == null && next != null) {
            displays?.registerDisplayListener(displayListener, Handler(Looper.getMainLooper()))
        } else if (fps != null && next == null) {
            displays?.unregisterDisplayListener(displayListener)
        }
        fps = next
        windowModeChanged()
    }

    fun windowModeChanged() {
        runCatching { updatePreference() }
            .onFailure { Log.w("CinemaRefreshRate", "Unable to update the display preference", it) }
    }

    private fun updatePreference() {
        val fps = fps
        if (fps == null ||
            (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && activity.isInMultiWindowMode) ||
            (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && activity.isInPictureInPictureMode)
        ) {
            clear()
            return
        }
        val display = activity.window.decorView.display?.takeIf { it.isValid }
        if (display == null) {
            clear()
            return
        }
        val current = display.mode
        val supportedModes = display.supportedModes
        fun sameResolution(a: Display.Mode, b: Display.Mode): Boolean =
            a.physicalWidth == b.physicalWidth && a.physicalHeight == b.physicalHeight
        request?.let { previous ->
            if (previous.displayId != display.displayId ||
                !sameResolution(current, previous.baseline) ||
                supportedModes.none { it.modeId == previous.baseline.modeId }
            ) clear()
        }
        // Compare with the mode before our first request. A successful switch
        // must not make the next update clear its own preference.
        val baseline = request?.baseline ?: current
        val modes = supportedModes.filter {
            sameResolution(it, baseline) &&
                (Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE ||
                    it.supportedHdrTypes.toSet() == baseline.supportedHdrTypes.toSet())
        }
        val modeId = selectRefreshMode(
            fps, baseline.refreshRate.toDouble(),
            modes.map { it.modeId to it.refreshRate.toDouble() },
        )
        val target = modes.firstOrNull { it.modeId == modeId }
        if (target == null) {
            clear()
            return
        }
        val attrs = activity.window.attributes
        if (attrs.preferredDisplayModeId == target.modeId) return
        val previousPreference = request?.takeIf {
            it.target.modeId == attrs.preferredDisplayModeId
        }?.previousPreference ?: attrs.preferredDisplayModeId
        attrs.preferredDisplayModeId = target.modeId
        activity.window.attributes = attrs
        request = Request(display.displayId, baseline, previousPreference, target)
    }
}
