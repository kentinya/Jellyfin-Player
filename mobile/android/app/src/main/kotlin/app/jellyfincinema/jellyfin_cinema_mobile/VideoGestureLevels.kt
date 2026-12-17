package app.jellyfincinema.jellyfin_cinema_mobile

import android.app.Activity
import android.content.Context
import android.media.AudioManager
import android.os.Build
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import kotlin.math.roundToInt

internal class VideoGestureLevels(
    private val activity: Activity,
    messenger: BinaryMessenger,
) {
    private val channel = MethodChannel(messenger, "app.jellyfincinema/video_gesture_levels")
    private val audio = activity.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private var brightnessOwner: Int? = null
    private var savedBrightness: Float? = null

    init {
        channel.setMethodCallHandler { call, result ->
            val owner = call.argument<Int>("owner")
            val mode = call.argument<String>("mode")
            val value = call.argument<Double>("value")?.takeIf { it.isFinite() }
            val answer = runCatching {
                when (call.method) {
                    "level" -> when (mode) {
                        "brightness" -> brightness()
                        "volume" -> volume()
                        else -> null
                    }
                    "set" -> if (owner == null || value == null || !canAdjust()) null else when (mode) {
                        "brightness" -> setBrightness(owner, value)
                        "volume" -> setVolume(value)
                        else -> null
                    }
                    "restore" -> {
                        if (owner != null && owner == brightnessOwner) restoreBrightness()
                        null
                    }
                    else -> null
                }
            }.getOrNull()
            if (call.method in setOf("level", "set", "restore")) result.success(answer)
            else result.notImplemented()
        }
    }

    private fun canAdjust() = !activity.isFinishing && !activity.isDestroyed &&
        activity.hasWindowFocus() &&
        (Build.VERSION.SDK_INT < 26 || !activity.isInPictureInPictureMode)

    private fun brightness(): Double {
        val windowValue = activity.window.attributes.screenBrightness
        if (windowValue in 0f..1f) return windowValue.toDouble()
        // Seed the gesture from Android's configured brightness; the actual
        // physical level under adaptive brightness isn't exposed by this API.
        val configured = Settings.System.getInt(activity.contentResolver, Settings.System.SCREEN_BRIGHTNESS, 128)
        return (configured / 255.0).coerceIn(0.06, 1.0)
    }

    private fun setBrightness(owner: Int, value: Double): Double {
        if (owner != brightnessOwner) {
            restoreBrightness()
            savedBrightness = activity.window.attributes.screenBrightness
            brightnessOwner = owner
        }
        val adjusted = value.coerceIn(0.06, 1.0).toFloat()
        if (activity.window.attributes.screenBrightness != adjusted) {
            activity.window.attributes = activity.window.attributes.apply { screenBrightness = adjusted }
        }
        return adjusted.toDouble()
    }

    private val stream = AudioManager.STREAM_MUSIC
    private fun minVolume() = if (Build.VERSION.SDK_INT >= 28) audio.getStreamMinVolume(stream) else 0
    private fun volume(): Double? {
        val min = minVolume()
        val max = audio.getStreamMaxVolume(stream)
        if (audio.isVolumeFixed || max <= min) return null
        return ((audio.getStreamVolume(stream) - min).toDouble() / (max - min)).coerceIn(0.0, 1.0)
    }

    private fun setVolume(value: Double): Double? {
        val min = minVolume()
        val max = audio.getStreamMaxVolume(stream)
        if (audio.isVolumeFixed || max <= min) return null
        val desired = min + ((max - min) * value.coerceIn(0.0, 1.0)).roundToInt()
        if (desired != audio.getStreamVolume(stream)) audio.setStreamVolume(stream, desired, 0)
        return volume()
    }

    fun restoreBrightness() {
        val previous = savedBrightness ?: return
        savedBrightness = null
        brightnessOwner = null
        activity.window.attributes = activity.window.attributes.apply { screenBrightness = previous }
    }

    fun dispose() {
        restoreBrightness()
        channel.setMethodCallHandler(null)
    }
}
