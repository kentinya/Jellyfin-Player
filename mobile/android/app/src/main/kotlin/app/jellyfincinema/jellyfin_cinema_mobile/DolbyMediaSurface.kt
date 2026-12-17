package app.jellyfincinema.jellyfin_cinema_mobile

import android.content.Context
import android.media.MediaCodecInfo.CodecProfileLevel
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.view.View
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.Tracks
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlaybackException
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.analytics.AnalyticsListener
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.PlayerView
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import okhttp3.OkHttpClient
import java.util.concurrent.TimeUnit

@OptIn(UnstableApi::class)
internal class DolbyMediaSurfaceFactory(private val messenger: BinaryMessenger) :
    PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, id: Int, args: Any?): PlatformView =
        DolbyMediaSurface(context, messenger, id)
}

@OptIn(UnstableApi::class)
private class DolbyMediaSurface(
    context: Context,
    messenger: BinaryMessenger,
    id: Int,
) : PlatformView {
    private val channel = MethodChannel(messenger, "app.jellyfincinema/dolby_surface/$id")
    private val main = Handler(Looper.getMainLooper())
    private val http = OkHttpClient.Builder()
        // The request may carry a Jellyfin token. Never forward it across a
        // redirect, including same-scheme redirects to a different host.
        .followRedirects(false)
        .followSslRedirects(false)
        .connectTimeout(12, TimeUnit.SECONDS)
        .readTimeout(20, TimeUnit.SECONDS)
        .build()
    private var expectedProfile: Int? = null
    private val player = ExoPlayer.Builder(
        context,
        DefaultRenderersFactory(context)
            // Use the system renderer first. The official FFmpeg extension
            // supplies PCM when the current device/route cannot play a track.
            .setExtensionRendererMode(DefaultRenderersFactory.EXTENSION_RENDERER_MODE_ON)
            .setEnableDecoderFallback(true)
            .setMediaCodecSelector { mime, secure, tunnel ->
                val candidates = MediaCodecSelector.DEFAULT.getDecoderInfos(mime, secure, tunnel)
                if (mime != MimeTypes.VIDEO_DOLBY_VISION) candidates else {
                    val expected = expectedProfile
                    candidates.filter { codec ->
                        expected != null && codec.hardwareAccelerated &&
                            codec.profileLevels.any { it.profile == expected }
                    }
                }
            },
    ).build()
    private val view = PlayerView(context).apply {
        useController = false
        resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FIT
        keepScreenOn = true
        player = this@DolbyMediaSurface.player
    }
    private var prepared = false
    private var disposed = false
    private var firstFrame = false
    private var inputMime: String? = null
    private var nativeDolbyDecoder = false
    private var audio = emptyList<Choice>()
    private var hasAudio = false
    private var audioFailureSent = false
    private var manualAudioOff = false
    private var audioRetried = false
    private var openGeneration = 0
    private var text = emptyList<Choice>()
    private val tick = object : Runnable {
        override fun run() {
            if (!disposed && prepared) {
                publish()
                main.postDelayed(this, 300)
            }
        }
    }

    private data class Choice(val id: String, val group: Tracks.Group, val index: Int) {
        fun serialize(): Map<String, Any?> {
            val f = group.getTrackFormat(index)
            return mapOf(
                "id" to id, "title" to f.label, "language" to f.language,
                "codec" to when (f.sampleMimeType) {
                    MimeTypes.AUDIO_AAC -> "aac"
                    MimeTypes.AUDIO_AC3 -> "ac3"
                    MimeTypes.AUDIO_E_AC3 -> "eac3"
                    MimeTypes.AUDIO_E_AC3_JOC -> "eac3-joc"
                    MimeTypes.AUDIO_TRUEHD -> "truehd"
                    MimeTypes.AUDIO_DTS -> "dts"
                    MimeTypes.AUDIO_DTS_HD -> "dts-hd"
                    MimeTypes.AUDIO_DTS_EXPRESS -> "dts-express"
                    else -> f.sampleMimeType?.substringAfter('/')
                },
                "channels" to f.channelCount.takeIf { it > 0 },
                "sampleRate" to f.sampleRate.takeIf { it > 0 },
                "bitrate" to f.bitrate.takeIf { it > 0 },
                "selected" to group.isTrackSelected(index),
            )
        }
    }

    init {
        player.setAudioAttributes(AudioAttributes.DEFAULT, true)
        player.addAnalyticsListener(object : AnalyticsListener {
            override fun onVideoInputFormatChanged(
                eventTime: AnalyticsListener.EventTime,
                format: Format,
                decoderReuseEvaluation: androidx.media3.exoplayer.DecoderReuseEvaluation?,
            ) {
                inputMime = format.sampleMimeType
                publish()
            }

            override fun onVideoDecoderInitialized(
                eventTime: AnalyticsListener.EventTime,
                decoderName: String,
                initializedTimestampMs: Long,
                initializationDurationMs: Long,
            ) {
                nativeDolbyDecoder = runCatching {
                    MediaCodecSelector.DEFAULT
                        .getDecoderInfos(MimeTypes.VIDEO_DOLBY_VISION, false, false)
                        .any { codec ->
                            codec.name == decoderName && codec.hardwareAccelerated &&
                                codec.profileLevels.any { it.profile == expectedProfile }
                        }
                }.getOrDefault(false)
                publish()
            }
        })
        player.addListener(object : Player.Listener {
            override fun onEvents(player: Player, events: Player.Events) = publish()
            override fun onRenderedFirstFrame() {
                firstFrame = true
                publish()
            }
            override fun onTracksChanged(tracks: Tracks) {
                audio = choices(tracks, C.TRACK_TYPE_AUDIO)
                text = choices(tracks, C.TRACK_TYPE_TEXT)
                hasAudio = tracks.groups.any { it.type == C.TRACK_TYPE_AUDIO }
                if (hasAudio && audio.isEmpty() && !manualAudioOff) reportAudioFailure()
                publish()
            }
            override fun onPlayerError(error: PlaybackException) {
                if (error is ExoPlaybackException &&
                    error.type == ExoPlaybackException.TYPE_RENDERER &&
                    (error.rendererFormat?.sampleMimeType?.startsWith("audio/") == true ||
                        error.rendererName?.contains("AudioRenderer") == true)) {
                    if (!tryAlternateAudio(error.rendererFormat)) reportAudioFailure()
                    return
                }
                val kind = when (error.errorCode) {
                    PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS,
                    PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED,
                    PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_TIMEOUT,
                    PlaybackException.ERROR_CODE_IO_FILE_NOT_FOUND -> "network"
                    else -> "decoder"
                }
                channel.invokeMethod("failure", kind)
            }
        })
        channel.setMethodCallHandler { call, result ->
            if (disposed) {
                result.error("dolby_closed", "Playback is closed", null)
                return@setMethodCallHandler
            }
            try {
                when (call.method) {
                    "open" -> {
                        val raw = call.argument<String>("uri") ?: error("No URI")
                        val url = Uri.parse(raw)
                        require(url.scheme == "https" && !url.host.isNullOrEmpty() &&
                                url.userInfo == null)
                        expectedProfile = when (call.argument<Int>("dvProfile")) {
                            5 -> CodecProfileLevel.DolbyVisionProfileDvheStn
                            7 -> CodecProfileLevel.DolbyVisionProfileDvheDtb
                            8 -> CodecProfileLevel.DolbyVisionProfileDvheSt
                            else -> error("Unverified Dolby Vision profile")
                        }
                        val headers = call.argument<Map<String, String>>("headers") ?: emptyMap()
                        val upstream = OkHttpDataSource.Factory(http)
                            .setDefaultRequestProperties(headers)
                        val media = MediaItem.fromUri(url)
                        openGeneration++
                        prepared = true
                        hasAudio = false
                        audio = emptyList()
                        text = emptyList()
                        manualAudioOff = false
                        audioRetried = false
                        audioFailureSent = false
                        player.trackSelectionParameters = player.trackSelectionParameters.buildUpon()
                            .clearOverridesOfType(C.TRACK_TYPE_AUDIO)
                            .setTrackTypeDisabled(C.TRACK_TYPE_AUDIO, false)
                            .build()
                        firstFrame = false
                        inputMime = null
                        nativeDolbyDecoder = false
                        // Muted until Flutter verifies the actual Dolby decoder.
                        player.volume = 0f
                        player.setMediaSource(ProgressiveMediaSource.Factory(upstream)
                            .createMediaSource(media), call.argument<Number>("start")?.toLong() ?: 0L)
                        player.prepare()
                        player.playWhenReady = call.argument<Boolean>("play") == true
                        main.removeCallbacks(tick)
                        main.post(tick)
                    }
                    "play" -> player.play()
                    "pause" -> player.pause()
                    "stop" -> {
                        openGeneration++
                        prepared = false
                        player.stop()
                    }
                    "unmute" -> player.volume = 1f
                    "seek" -> player.seekTo(call.argument<Number>("position")?.toLong() ?: 0L)
                    "speed" -> player.setPlaybackSpeed(
                        (call.argument<Double>("value") ?: 1.0).coerceIn(.5, 2.0).toFloat())
                    "audio" -> {
                        val target = call.argument<String>("track")
                        if (target == "no" || target == "auto" || audio.any { it.id == target }) {
                            manualAudioOff = target == "no"
                            select(audio, C.TRACK_TYPE_AUDIO, target)
                            if (audioFailureSent && prepared) {
                                audioFailureSent = false
                                if (player.playbackState == Player.STATE_IDLE) player.prepare()
                            }
                        }
                    }
                    "subtitle" -> select(text, C.TRACK_TYPE_TEXT, call.argument<String>("track"))
                    "shutdown" -> close()
                    else -> {
                        result.notImplemented()
                        return@setMethodCallHandler
                    }
                }
                result.success(null)
            } catch (_: Exception) {
                result.error("dolby_playback_failed", "Unable to perform Dolby playback operation", null)
            }
        }
    }

    private fun reportAudioFailure() {
        if (!prepared || disposed || audioFailureSent) return
        audioFailureSent = true
        channel.invokeMethod("failure", "audio")
    }

    private fun tryAlternateAudio(failedFormat: Format?): Boolean {
        if (!prepared || disposed || manualAudioOff || audioRetried) return false
        val selected = audio.firstOrNull { it.group.isTrackSelected(it.index) }
        val failed = failedFormat ?: selected?.let { it.group.getTrackFormat(it.index) }
            ?: return false
        val sameLanguage = failed.language?.takeIf { it.isNotBlank() && it != "und" }
        val alternative = audio.filter {
            it.id != selected?.id && it.group.getTrackFormat(it.index) != failed
        }.minByOrNull {
            val f = it.group.getTrackFormat(it.index)
            when {
                sameLanguage != null && f.language == sameLanguage -> 0
                (f.selectionFlags and C.SELECTION_FLAG_DEFAULT) != 0 -> 1
                else -> 2
            }
        } ?: return false
        audioRetried = true
        val position = player.currentPosition.coerceAtLeast(0L)
        val generation = openGeneration
        // ExoPlayer enters IDLE after delivering onPlayerError. Re-prepare
        // after that transition, retaining the same URL, video and position.
        main.post {
            if (prepared && !disposed && generation == openGeneration) {
                applySelection(C.TRACK_TYPE_AUDIO, false, alternative)
                player.seekTo(position)
                player.prepare()
            }
        }
        return true
    }

    private fun choices(tracks: Tracks, type: Int): List<Choice> =
        tracks.groups.flatMapIndexed { groupIndex, group ->
            if (group.type != type) emptyList() else
                (0 until group.length).mapNotNull { index ->
                    if (group.isTrackSupported(index)) Choice("$groupIndex:$index", group, index) else null
                }
        }

    private fun select(options: List<Choice>, type: Int, target: String?) {
        val choice = options.firstOrNull { it.id == target }
        if (target !in setOf("auto", "no") && choice == null) return
        applySelection(type, target == "no", choice)
    }

    private fun applySelection(type: Int, off: Boolean, choice: Choice?) {
        val params = player.trackSelectionParameters.buildUpon()
            .clearOverridesOfType(type)
            .setTrackTypeDisabled(type, off)
        if (choice != null) {
            params.addOverride(TrackSelectionOverride(choice.group.mediaTrackGroup, listOf(choice.index)))
        }
        player.trackSelectionParameters = params.build()
    }

    private fun publish() {
        if (!prepared || disposed) return
        val duration = player.duration.takeIf { it != C.TIME_UNSET } ?: 0L
        channel.invokeMethod("state", mapOf(
            "playing" to player.isPlaying,
            "buffering" to (player.playbackState == Player.STATE_BUFFERING),
            "completed" to (player.playbackState == Player.STATE_ENDED),
            "position" to player.currentPosition.coerceAtLeast(0L),
            "duration" to duration.coerceAtLeast(0L),
            "width" to player.videoSize.width,
            "height" to player.videoSize.height,
            "rate" to player.playbackParameters.speed.toDouble(),
            "dolby" to (firstFrame && inputMime == MimeTypes.VIDEO_DOLBY_VISION && nativeDolbyDecoder),
            "audioReady" to (player.playbackState == Player.STATE_READY && !audioFailureSent &&
                (!hasAudio || manualAudioOff || audio.any { it.group.isTrackSelected(it.index) })),
            "audio" to audio.map { it.serialize() },
            "text" to text.map { it.serialize() },
        ))
    }

    override fun getView(): View = view

    private fun close() {
        if (disposed) return
        disposed = true
        main.removeCallbacks(tick)
        view.player = null
        player.release()
        channel.setMethodCallHandler(null)
        http.dispatcher.cancelAll()
    }

    override fun dispose() = close()
}
