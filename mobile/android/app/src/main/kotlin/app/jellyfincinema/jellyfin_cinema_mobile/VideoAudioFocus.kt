package app.jellyfincinema.jellyfin_cinema_mobile

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.AudioAttributes
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Focus for libmpv video. Media3 keeps its own focus and noisy handling. */
internal class VideoAudioFocus(context: Context, messenger: BinaryMessenger) {
    private val app = context.applicationContext
    private val audio = app.getSystemService(AudioManager::class.java)
    private val handler = Handler(Looper.getMainLooper())
    private val channel = MethodChannel(messenger, "app.jellyfincinema/video_audio_focus")
    private val attributes = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_MEDIA)
        .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE)
        .build()

    private class Lease(val token: Long) {
        lateinit var listener: AudioManager.OnAudioFocusChangeListener
        var request: AudioFocusRequest? = null
        var granted = false
        var interrupted = false
        var routeIds: Set<Int> = emptySet()
    }

    private var active: Lease? = null
    private var watching = false
    private val noisy = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.action == AudioManager.ACTION_AUDIO_BECOMING_NOISY) {
                active?.let { interrupt(it, "noisy") }
            }
        }
    }
    private val devices = object : AudioDeviceCallback() {
        override fun onAudioDevicesAdded(added: Array<out AudioDeviceInfo>) {
            active?.let { it.routeIds = routedHeadphones() }
        }

        override fun onAudioDevicesRemoved(removed: Array<out AudioDeviceInfo>) {
            val lease = active ?: return
            // Do not pause because a different, unused Bluetooth accessory disconnected.
            if (removed.any { it.id in lease.routeIds }) interrupt(lease, "noisy")
            else lease.routeIds = routedHeadphones()
        }
    }

    init {
        channel.setMethodCallHandler { call, result ->
            val token = (call.arguments as? Number)?.toLong()
            when (call.method) {
                "acquire" -> result.success(token != null && acquire(token))
                "release" -> {
                    if (active?.token == token) release()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun acquire(token: Long): Boolean {
        if (active?.token == token) return active?.interrupted == false
        release()
        if (audio == null) return false
        val lease = Lease(token)
        lease.listener = AudioManager.OnAudioFocusChangeListener { change ->
            // The common handler also serializes callbacks from legacy Android.
            if (change < 0) handler.post { interrupt(lease, "focus") }
            // Never play again merely because focus became available.
        }
        active = lease
        return runCatching {
            val reply = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val request = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
                    .setAudioAttributes(attributes)
                    .setWillPauseWhenDucked(true)
                    .setAcceptsDelayedFocusGain(false)
                    .setOnAudioFocusChangeListener(lease.listener, handler)
                    .build()
                lease.request = request
                audio.requestAudioFocus(request)
            } else {
                audio.requestAudioFocus(
                    lease.listener, AudioManager.STREAM_MUSIC, AudioManager.AUDIOFOCUS_GAIN,
                )
            }
            lease.granted = reply == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
            if (lease.granted) {
                val filter = IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    app.registerReceiver(noisy, filter, Context.RECEIVER_NOT_EXPORTED)
                } else {
                    app.registerReceiver(noisy, filter)
                }
                watching = true
                lease.routeIds = routedHeadphones()
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    audio.registerAudioDeviceCallback(devices, handler)
                }
            }
            lease.granted
        }.getOrDefault(false).also { granted -> if (!granted) release() }
    }

    private fun routedHeadphones(): Set<Int> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU || audio == null) {
            return emptySet()
        }
        return runCatching {
            audio.getAudioDevicesForAttributes(attributes).filter {
                when (it.type) {
                    AudioDeviceInfo.TYPE_WIRED_HEADSET,
                    AudioDeviceInfo.TYPE_WIRED_HEADPHONES,
                    AudioDeviceInfo.TYPE_USB_HEADSET,
                    AudioDeviceInfo.TYPE_BLUETOOTH_A2DP,
                    AudioDeviceInfo.TYPE_BLUETOOTH_SCO,
                    AudioDeviceInfo.TYPE_BLE_HEADSET,
                    AudioDeviceInfo.TYPE_BLE_SPEAKER,
                    AudioDeviceInfo.TYPE_HEARING_AID -> true
                    else -> false
                }
            }.map { it.id }.toSet()
        }.getOrDefault(emptySet())
    }

    private fun interrupt(lease: Lease, reason: String) {
        if (active !== lease || !lease.granted || lease.interrupted) return
        lease.interrupted = true
        channel.invokeMethod("interrupt", mapOf("token" to lease.token, "reason" to reason))
    }

    @Suppress("DEPRECATION")
    private fun release() {
        val lease = active ?: return
        active = null
        if (watching) {
            watching = false
            runCatching { app.unregisterReceiver(noisy) }
            runCatching { audio?.unregisterAudioDeviceCallback(devices) }
        }
        if (lease.granted) runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                lease.request?.let { audio?.abandonAudioFocusRequest(it) }
            } else {
                audio?.abandonAudioFocus(lease.listener)
            }
        }
    }

    fun dispose() {
        release()
        channel.setMethodCallHandler(null)
    }
}
