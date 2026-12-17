package app.jellyfincinema.jellyfin_cinema_mobile

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ServiceInfo
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaMetadata
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

internal data class MusicSystemState(
    val title: String = "Jellyfin Cinema",
    val artist: String = "",
    val duration: Long = 0,
    val position: Long = 0,
    val playing: Boolean = false,
    val loading: Boolean = true,
    val hasTrack: Boolean = false,
    val previous: Boolean = false,
    val next: Boolean = false,
    val focusResumePending: Boolean = false,
    val networkStream: Boolean = false,
) {
    companion object {
        fun from(raw: Map<*, *>): MusicSystemState = MusicSystemState(
            (raw["title"] as? String).orEmpty().trim().take(160).ifEmpty { "Jellyfin Cinema" },
            (raw["artist"] as? String).orEmpty().trim().take(160),
            (raw["duration"] as? Number)?.toLong()?.coerceAtLeast(0) ?: 0,
            (raw["position"] as? Number)?.toLong()?.coerceAtLeast(0) ?: 0,
            raw["playing"] == true, raw["loading"] == true, raw["hasTrack"] == true,
            raw["previous"] == true, raw["next"] == true,
            raw["focusResumePending"] == true, raw["networkStream"] == true,
        )
    }
}

@Suppress("DEPRECATION")
internal object MusicSystemBridge {
    private const val CHANNEL = "app.jellyfincinema/music_system"
    private val handler = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null
    private var binding: BinaryMessenger? = null
    private var app: Context? = null
    private var focus: AudioFocusRequest? = null
    private var focusHeld = false
    private var focusTransientLoss = false
    private var legacyFocusListener: AudioManager.OnAudioFocusChangeListener? = null
    private var focusEpoch = 0L

    var service: MusicForegroundService? = null
    var owner: Long = 0
        private set
    var state = MusicSystemState()
        private set

    fun bind(context: Context, messenger: BinaryMessenger) {
        channel?.setMethodCallHandler(null)
        binding = messenger
        app = context.applicationContext
        channel = MethodChannel(messenger, CHANNEL).also { port ->
            port.setMethodCallHandler { call, result ->
                val token = call.argument<Number>("owner")?.toLong() ?: 0L
                if (token <= 0L) {
                    result.error("invalid_music_owner", "Invalid music session", null)
                    return@setMethodCallHandler
                }
                when (call.method) {
                    "acquire" -> result.success(acquire(token))
                    "publish" -> {
                        if (token == owner) {
                            val data = call.arguments as? Map<*, *>
                            if (data != null) {
                                state = MusicSystemState.from(data)
                                if (!state.playing && !state.loading &&
                                    !state.focusResumePending
                                ) abandonFocus()
                                service?.refresh(token, state)
                            }
                        }
                        result.success(null)
                    }
                    "release" -> {
                        close(token)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    fun unbind(messenger: BinaryMessenger) {
        if (binding !== messenger) return
        close(owner)
        channel?.setMethodCallHandler(null)
        channel = null
        binding = null
    }

    private fun acquire(token: Long): String {
        val ctx = app ?: return "foreground"
        if (owner != 0L && owner != token) {
            emit("pause")
            close(owner)
        }
        owner = token
        if (focusTransientLoss) return "denied"
        if (!runCatching { requestFocus() }.getOrDefault(false)) {
            close(token)
            return "denied"
        }
        // A paused notification session may resume directly in the service.
        // On first play we enter it only on an explicit foreground user action.
        if (service?.activeOwner == token) return "background"
        val intent = Intent(ctx, MusicForegroundService::class.java)
            .setAction(MusicForegroundService.START)
            .putExtra(MusicForegroundService.OWNER, token)
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) ctx.startForegroundService(intent)
            else ctx.startService(intent)
            "background"
        } catch (_: RuntimeException) {
            "foreground"
        }
    }

    private fun requestFocus(): Boolean {
        if (focusHeld) return true
        val audio = app?.getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return false
        val token = owner
        val epoch = ++focusEpoch
        val focusListener = AudioManager.OnAudioFocusChangeListener { change ->
            handler.post {
                if (owner != token || focusEpoch != epoch) return@post
                when (change) {
                    AudioManager.AUDIOFOCUS_LOSS -> {
                        abandonFocus()
                        emit("focusLoss", token)
                    }
                    AudioManager.AUDIOFOCUS_LOSS_TRANSIENT,
                    AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK -> {
                        if (!focusTransientLoss) {
                            focusTransientLoss = true
                            emit("focusTransientLoss", token)
                        }
                    }
                    AudioManager.AUDIOFOCUS_GAIN -> {
                        if (focusTransientLoss) {
                            focusTransientLoss = false
                            emit("focusGain", token)
                        }
                    }
                }
            }
        }
        val response = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val request = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
                .setAudioAttributes(AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC).build())
                .setWillPauseWhenDucked(true)
                .setOnAudioFocusChangeListener(focusListener, handler)
                .build()
            focus = request
            audio.requestAudioFocus(request)
        } else {
            legacyFocusListener = focusListener
            audio.requestAudioFocus(focusListener, AudioManager.STREAM_MUSIC, AudioManager.AUDIOFOCUS_GAIN)
        }
        focusHeld = response == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
        if (!focusHeld) abandonFocus()
        return focusHeld
    }

    private fun abandonFocus() {
        focusEpoch++
        val audio = app?.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
        if (focusHeld && audio != null) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                focus?.let { audio.abandonAudioFocusRequest(it) }
            } else {
                legacyFocusListener?.let { audio.abandonAudioFocus(it) }
            }
        }
        focus = null
        legacyFocusListener = null
        focusHeld = false
        focusTransientLoss = false
    }

    fun emit(command: String, expected: Long = owner) {
        if (expected > 0 && owner == expected) {
            channel?.invokeMethod("command", mapOf("owner" to expected, "action" to command))
        }
    }

    fun close(token: Long, stopService: Boolean = true) {
        if (token == 0L || owner != token) return
        owner = 0
        state = MusicSystemState()
        abandonFocus()
        if (stopService) app?.let { it.stopService(Intent(it, MusicForegroundService::class.java)) }
    }
}

@Suppress("DEPRECATION")
class MusicForegroundService : Service() {
    companion object {
        private const val NOTIFICATION_ID = 3447
        private const val NOTIFICATION_CHANNEL = "jellyfin_music"
        const val START = "cinema.music.start"
        const val OWNER = "music_owner"
        private const val PLAY = "cinema.music.play"
        private const val PAUSE = "cinema.music.pause"
        private const val NEXT = "cinema.music.next"
        private const val PREVIOUS = "cinema.music.previous"
        private const val STOP = "cinema.music.stop"
    }

    private val handler = Handler(Looper.getMainLooper())
    private lateinit var session: MediaSession
    private lateinit var notifications: NotificationManager
    private var wakeLock: PowerManager.WakeLock? = null
    private val streamingWifi by lazy { MusicStreamingWifiLock(this, handler) }
    private var primed = false
    private var lastNotificationKey: List<Any>? = null
    private var idleSince: Long? = null
    private val idle = Runnable {
        val token = activeOwner
        if (token != 0L && !MusicSystemBridge.state.playing && !MusicSystemBridge.state.loading) {
            stopSelf()
        }
    }
    var activeOwner = 0L
        private set

    private val noisy = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent?.action == AudioManager.ACTION_AUDIO_BECOMING_NOISY) dispatch("pause")
        }
    }

    override fun onCreate() {
        super.onCreate()
        MusicSystemBridge.service = this
        notifications = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            notifications.createNotificationChannel(NotificationChannel(
                NOTIFICATION_CHANNEL, "音乐播放", NotificationManager.IMPORTANCE_LOW
            ).apply {
                setSound(null, null)
                setShowBadge(false)
            })
        }
        session = MediaSession(this, "Jellyfin Cinema Music").apply {
            setCallback(object : MediaSession.Callback() {
                override fun onPlay() = dispatch("play")
                override fun onPause() = dispatch("pause")
                override fun onSkipToNext() = dispatch("next")
                override fun onSkipToPrevious() = dispatch("previous")
                override fun onStop() = dispatch("stop")
            })
            setFlags(MediaSession.FLAG_HANDLES_MEDIA_BUTTONS or MediaSession.FLAG_HANDLES_TRANSPORT_CONTROLS)
            setSessionActivity(contentIntent())
        }
        val filter = IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(noisy, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            registerReceiver(noisy, filter)
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val token = intent?.getLongExtra(OWNER, 0) ?: 0
        if (token == 0L || token != MusicSystemBridge.owner) {
            // A late startForegroundService may arrive after the route closed.
            // Fulfil its promotion deadline, then remove the stale service.
            if (!primed && intent?.action == START) {
                runCatching { promote(notification(MusicSystemState())) }
            }
            if (!primed || activeOwner == 0L) stopSelf(startId)
            return START_NOT_STICKY
        }
        if (intent?.action == START) {
            activeOwner = token
            session.isActive = true
            val data = MusicSystemBridge.state
            try {
                promote(notification(data))
                primed = true
                refresh(token, data)
            } catch (_: RuntimeException) {
                MusicSystemBridge.emit("serviceStopped", token)
                stopSelf(startId)
            }
        } else if (activeOwner == token) {
            when (intent?.action) {
                PLAY -> dispatch("play")
                PAUSE -> dispatch("pause")
                NEXT -> dispatch("next")
                PREVIOUS -> dispatch("previous")
                STOP -> dispatch("stop")
            }
        }
        return START_NOT_STICKY
    }

    private fun dispatch(command: String) {
        if (activeOwner == 0L || activeOwner != MusicSystemBridge.owner) return
        val data = MusicSystemBridge.state
        if ((command == "next" && !data.next) || (command == "previous" && !data.previous)) return
        MusicSystemBridge.emit(command, activeOwner)
    }

    internal fun refresh(token: Long, data: MusicSystemState) {
        if (!primed || token != activeOwner) return
        val state = when {
            data.loading -> PlaybackState.STATE_BUFFERING
            data.playing -> PlaybackState.STATE_PLAYING
            else -> PlaybackState.STATE_PAUSED
        }
        var actions = PlaybackState.ACTION_PLAY or PlaybackState.ACTION_PAUSE or
            PlaybackState.ACTION_PLAY_PAUSE or PlaybackState.ACTION_STOP
        if (data.previous) actions = actions or PlaybackState.ACTION_SKIP_TO_PREVIOUS
        if (data.next) actions = actions or PlaybackState.ACTION_SKIP_TO_NEXT
        session.setPlaybackState(PlaybackState.Builder()
            .setActions(actions)
            .setState(state, data.position, if (data.playing) 1f else 0f, SystemClock.elapsedRealtime())
            .build())
        val key = listOf(data.title, data.artist, data.duration, data.playing, data.loading, data.previous, data.next)
        if (lastNotificationKey != key) {
            lastNotificationKey = key
            session.setMetadata(MediaMetadata.Builder()
                .putString(MediaMetadata.METADATA_KEY_TITLE, data.title)
                .putString(MediaMetadata.METADATA_KEY_ARTIST, data.artist)
                .putLong(MediaMetadata.METADATA_KEY_DURATION, data.duration)
                .build())
            notifications.notify(NOTIFICATION_ID, notification(data))
        }
        val working = data.playing || data.loading
        if (working) {
            handler.removeCallbacks(idle)
            idleSince = null
        } else if (idleSince == null) {
            idleSince = SystemClock.elapsedRealtime()
            handler.postDelayed(idle, 10 * 60 * 1000L)
        }
        keepAwake(working)
        streamingWifi.refresh(working && data.hasTrack && data.networkStream)
    }

    private fun keepAwake(enabled: Boolean) {
        if (enabled) {
            if (wakeLock == null) {
                val manager = getSystemService(Context.POWER_SERVICE) as PowerManager
                wakeLock = manager.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "JellyfinCinema:Music")
                wakeLock?.setReferenceCounted(false)
            }
            if (wakeLock?.isHeld != true) wakeLock?.acquire(60 * 60 * 1000L)
        } else if (wakeLock?.isHeld == true) {
            wakeLock?.release()
        }
    }

    private fun promote(notification: Notification) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK)
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun contentIntent(): PendingIntent = PendingIntent.getActivity(
        this, 0, Intent(this, MainActivity::class.java)
            .setFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )

    private fun action(id: Int, name: String, command: String, icon: Int): Notification.Action {
        val intent = Intent(this, MusicForegroundService::class.java)
            .setAction(command).putExtra(OWNER, activeOwner)
        val pending = PendingIntent.getService(this, id, intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        return Notification.Action.Builder(icon, name, pending).build()
    }

    private fun notification(data: MusicSystemState): Notification {
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O)
            Notification.Builder(this, NOTIFICATION_CHANNEL)
        else Notification.Builder(this).setPriority(Notification.PRIORITY_LOW)
        val buttons = mutableListOf<Notification.Action>()
        if (data.previous) buttons.add(action(1, "上一首", PREVIOUS, android.R.drawable.ic_media_previous))
        buttons.add(if (data.playing || data.loading)
            action(2, "暂停", PAUSE, android.R.drawable.ic_media_pause)
        else action(3, "播放", PLAY, android.R.drawable.ic_media_play))
        if (data.next) buttons.add(action(4, "下一首", NEXT, android.R.drawable.ic_media_next))
        buttons.forEach { builder.addAction(it) }
        return builder
            .setContentTitle(data.title)
            .setContentText(data.artist)
            .setSmallIcon(R.drawable.ic_music_notification)
            .setContentIntent(contentIntent())
            .setDeleteIntent(PendingIntent.getService(
                this, 5, Intent(this, MusicForegroundService::class.java)
                    .setAction(STOP).putExtra(OWNER, activeOwner),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            ))
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setCategory(Notification.CATEGORY_TRANSPORT)
            .setOnlyAlertOnce(true)
            .setOngoing(data.playing || data.loading)
            .setStyle(Notification.MediaStyle().setMediaSession(session.sessionToken)
                .setShowActionsInCompactView(*buttons.indices.toList().toIntArray()))
            .build()
    }

    override fun onDestroy() {
        handler.removeCallbacksAndMessages(null)
        keepAwake(false)
        streamingWifi.close()
        runCatching { unregisterReceiver(noisy) }
        session.isActive = false
        session.release()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) stopForeground(STOP_FOREGROUND_REMOVE)
        else stopForeground(true)
        if (MusicSystemBridge.service === this) MusicSystemBridge.service = null
        val token = activeOwner
        if (MusicSystemBridge.owner == token && token != 0L) {
            MusicSystemBridge.emit("serviceStopped", token)
            MusicSystemBridge.close(token, stopService = false)
        }
        super.onDestroy()
    }
}
