package app.jellyfincinema.jellyfin_cinema_mobile

import android.annotation.TargetApi
import android.app.Activity
import android.app.PendingIntent
import android.app.PictureInPictureParams
import android.app.RemoteAction
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Rect
import android.graphics.drawable.Icon
import android.os.Build
import android.util.Rational
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import kotlin.math.roundToInt

internal class VideoPictureInPicture(
    private val activity: Activity,
    messenger: BinaryMessenger,
) {
    private val channel = MethodChannel(messenger, "app.jellyfincinema/video_pip")
    private var active = false
    private var owner: Int? = null
    private var aspect = 16.0 / 9
    private var sourceAspect = aspect
    private var playing = false

    init {
        channel.setMethodCallHandler { call, result ->
            val id = call.argument<Int>("owner")
            when (call.method) {
                "supported" -> result.success(supported())
                "enter" -> {
                    val ratio = call.argument<Double>("aspect")
                    result.success(
                        id != null && ratio != null && ratio.isFinite() &&
                            enter(id, ratio, call.argument<Boolean>("playing") == true)
                    )
                }
                "playing" -> {
                    if (id != null && id == owner && active && Build.VERSION.SDK_INT >= 26) {
                        playing = call.argument<Boolean>("playing") == true
                        runCatching { activity.setPictureInPictureParams(params(sourceHint = false)) }
                    }
                    result.success(null)
                }
                "release" -> {
                    if (id != null && id == owner) {
                        owner = null
                        VideoPipActionReceiver.listener = null
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun supported() = Build.VERSION.SDK_INT >= 26 &&
        activity.packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)

    private fun enter(id: Int, ratio: Double, isPlaying: Boolean): Boolean {
        if (!supported() || Build.VERSION.SDK_INT < 26 || active ||
            activity.isInPictureInPictureMode || activity.isFinishing || activity.isDestroyed) return false
        owner = id
        sourceAspect = ratio.coerceIn(0.18, 5.55)
        aspect = sourceAspect.coerceIn(0.419, 2.38)
        playing = isPlaying
        val entered = runCatching {
            activity.enterPictureInPictureMode(params(sourceHint = true))
        }.getOrDefault(false)
        if (!entered) owner = null
        return entered
    }

    @TargetApi(26)
    private fun params(sourceHint: Boolean): PictureInPictureParams {
        val ratio = Rational((aspect * 10000).roundToInt(), 10000)
        val builder = PictureInPictureParams.Builder().setAspectRatio(ratio)
        if (Build.VERSION.SDK_INT >= 31) builder.setAutoEnterEnabled(false)
        if (sourceHint) {
            val rect = Rect()
            val content = activity.findViewById<android.view.View>(android.R.id.content)
            if (content != null && content.getGlobalVisibleRect(rect) && rect.width() > 0 && rect.height() > 0) {
                val height = (rect.width() / sourceAspect).roundToInt()
                if (height <= rect.height()) {
                    val top = rect.centerY() - height / 2
                    rect.set(rect.left, top, rect.right, top + height)
                } else {
                    val width = (rect.height() * sourceAspect).roundToInt()
                    val left = rect.centerX() - width / 2
                    rect.set(left, rect.top, left + width, rect.bottom)
                }
                builder.setSourceRectHint(rect)
            }
        }
        val label = if (playing) "暂停" else "播放"
        val command = Intent(activity, VideoPipActionReceiver::class.java).apply {
            action = if (playing) "pause" else "play"
            putExtra("owner", owner ?: -1)
        }
        val pending = PendingIntent.getBroadcast(activity, owner ?: -1, command,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val drawable = if (playing) android.R.drawable.ic_media_pause else android.R.drawable.ic_media_play
        return builder.setActions(listOf(RemoteAction(
            Icon.createWithResource(activity, drawable), label, label, pending,
        ))).build()
    }

    fun modeChanged(inPip: Boolean) {
        active = inPip
        val id = owner ?: return
        if (inPip) VideoPipActionReceiver.listener = ::dispatchAction
        // Retain the owner until stop or another enter, since dismissal can
        // report mode=false before onStop. Commands are rejected once inactive.
        channel.invokeMethod("mode", mapOf("owner" to id, "active" to inPip))
    }

    fun activityStarted() {
        val id = owner ?: return
        channel.invokeMethod("started", mapOf("owner" to id))
    }

    fun activityStopped() {
        val id = owner ?: return
        channel.invokeMethod("stopped", mapOf("owner" to id))
    }

    private fun dispatchAction(id: Int, command: String) {
        if (active && id == owner && command in setOf("play", "pause")) {
            channel.invokeMethod(command, mapOf("owner" to id))
        }
    }

    fun dispose() {
        VideoPipActionReceiver.listener = null
        channel.setMethodCallHandler(null)
    }
}

class VideoPipActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        listener?.invoke(intent.getIntExtra("owner", -1), intent.action ?: return)
    }

    companion object {
        internal var listener: ((Int, String) -> Unit)? = null
    }
}
