package app.jellyfincinema.jellyfin_cinema_mobile

import android.content.Context
import android.graphics.Color
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.media.MediaCodec
import android.media.MediaCodecInfo.CodecProfileLevel
import android.media.MediaFormat
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.Display
import android.view.Gravity
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import android.view.accessibility.CaptioningManager
import android.widget.FrameLayout
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.ParserException
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.Tracks
import androidx.media3.common.text.Cue
import androidx.media3.common.text.CueGroup
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.HttpDataSource
import androidx.media3.datasource.DataSourceException
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlaybackException
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.Renderer
import androidx.media3.exoplayer.analytics.AnalyticsListener
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.mediacodec.MediaCodecAdapter
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector
import androidx.media3.exoplayer.mediacodec.MediaCodecUtil
import androidx.media3.exoplayer.mediacodec.SynchronousMediaCodecAdapter
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import androidx.media3.exoplayer.upstream.DefaultLoadErrorHandlingPolicy
import androidx.media3.exoplayer.upstream.LoadErrorHandlingPolicy
import androidx.media3.exoplayer.upstream.Loader
import androidx.media3.exoplayer.text.TextOutput
import androidx.media3.exoplayer.text.TextRenderer
import androidx.media3.exoplayer.video.MediaCodecVideoRenderer
import androidx.media3.exoplayer.video.VideoRendererEventListener
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.CaptionStyleCompat
import androidx.media3.ui.PlayerView
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import okhttp3.OkHttpClient
import java.net.Proxy
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import javax.net.ssl.SSLException

@OptIn(UnstableApi::class)
internal class DolbyMediaSurfaceFactory(private val messenger: BinaryMessenger) :
    PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, id: Int, args: Any?): PlatformView =
        DolbyMediaSurface(context, messenger, id,
            softwareVideo = (args as? Map<*, *>)?.get("softwareVideo") == true,
            verifyHdr10Plus = (args as? Map<*, *>)?.get("verifyHdr10Plus") == true,
            captionStyle = MobileCaptionStyle((args as? Map<*, *>)?.get("captionStyle") as? Map<*, *>))
}

@OptIn(UnstableApi::class)
private class DolbyMediaSurface(
    context: Context,
    messenger: BinaryMessenger,
    id: Int,
    private val softwareVideo: Boolean,
    private val verifyHdr10Plus: Boolean,
    captionStyle: MobileCaptionStyle,
) : PlatformView {
    private val channel = MethodChannel(messenger, "app.jellyfincinema/dolby_surface/$id")
    @Volatile private var diagnoseVideo = false
    @Volatile private var expectedTransfer: Int? = null
    private var alternativeInputMime: String? = null
    private val videoLogTag = "CinemaMedia3"
    private fun logVideoCodecError(stage: String, error: Throwable) {
        val causes = generateSequence(error) { it.cause }.take(8).joinToString(" <- ") {
            val site = it.stackTrace.take(4).joinToString(",") { frame ->
                "${frame.className}.${frame.methodName}:${frame.lineNumber}"
            }
            val code = (it as? MediaCodec.CodecException)?.errorCode
            "${it.javaClass.name}(code=$code) at $site"
        }
        Log.e(videoLogTag, "$stage $causes")
    }
    private val main = Handler(Looper.getMainLooper())
    private val http = OkHttpClient.Builder()
        // The request may carry a Jellyfin token. Never forward it across a
        // redirect, including same-scheme redirects to a different host.
        .followRedirects(false)
        .followSslRedirects(false)
        .connectTimeout(12, TimeUnit.SECONDS)
        .readTimeout(20, TimeUnit.SECONDS)
        .build()
    private val loopbackHttp = http.newBuilder().proxy(Proxy.NO_PROXY).build()
    // The Dart resolver returns a cross-origin CDN URL with no credentials.
    // Let this anonymous HTTPS-only client follow further HTTPS redirects.
    private val anonymousHttps = http.newBuilder().followRedirects(true).build()
    private var expectedProfile: Int? = null
    @Volatile private var strictSurface = false
    @Volatile private var processingSdr = false
    @Volatile private var pqBridge: SdrPqBridge? = null
    private var pqHolderCallback: SurfaceHolder.Callback? = null
    private var pqShown = false
    private var pqFailed = false
    @Volatile private var sdrInputExplicitlyTagged = false
    private var expectHdr10Base = false
    @Volatile private var hdr10PlusMime: String? = null
    @Volatile private var frameHdr10Plus = false
    private var nativeMain10Decoder = false
    private val hevcMain10Profiles = setOf(CodecProfileLevel.HEVCProfileMain10,
        CodecProfileLevel.HEVCProfileMain10HDR10, CodecProfileLevel.HEVCProfileMain10HDR10Plus)
    private fun hdr10PlusProfile(mime: String) = if (mime == MimeTypes.VIDEO_H265)
        CodecProfileLevel.HEVCProfileMain10HDR10Plus
    else CodecProfileLevel.AV1ProfileMain10HDR10Plus
    private val hdmiAudio = AndroidHdmiAudio(context)
    @Volatile private var preferHdmiAudio = false
    @Volatile private var audioAtNormalRate = true
    private var audioOutputSink: MobileRouteAudioSink? = null
    private var pcmRetried = false
    private val textSelector = Media3DualTextSelector(context)
    private val captionWorker = Executors.newSingleThreadExecutor()
    private val primaryTextView = Media3DialogueView(context, captionStyle)
    private val secondaryView = Media3DialogueView(context, captionStyle, secondary = true)
    private var primaryCaption: Media3ExternalCaption? = null
    private var secondaryCaption: Media3ExternalCaption? = null
    private var embeddedSecondaryGroup: String? = null
    private var primaryCaptionRevision = 0
    private var secondaryCaptionRevision = 0
    private var shownPrimary: List<Cue> = emptyList()
    private var shownSecondary: List<Cue> = emptyList()
    private val captionClock = object : Runnable {
        override fun run() {
            if (!disposed && prepared && (primaryCaption != null || secondaryCaption != null)) {
                renderExternal()
                main.postDelayed(this, 80L)
            }
        }
    }
    private val player = ExoPlayer.Builder(
        context,
        object : DefaultRenderersFactory(context) {
            override fun getCodecAdapterFactory(): MediaCodecAdapter.Factory {
                val delegate = super.getCodecAdapterFactory()
                return MediaCodecAdapter.Factory { configuration ->
                    if (!diagnoseVideo || configuration.format.sampleMimeType?.startsWith("video/") != true) {
                        return@Factory delegate.createAdapter(configuration)
                    }
                    val format = configuration.mediaFormat
                    val decoder = configuration.codecInfo.name
                    val profile = runCatching { format.getInteger(MediaFormat.KEY_PROFILE) }.getOrNull()
                    val level = runCatching { format.getInteger(MediaFormat.KEY_LEVEL) }.getOrNull()
                    Log.i(videoLogTag, "initialize decoder=$decoder mime=${format.getString(MediaFormat.KEY_MIME)}" +
                        " size=${configuration.format.width}x${configuration.format.height}" +
                        " fps=${configuration.format.frameRate} profile=$profile level=$level" +
                        " csdBytes=${configuration.format.initializationData.map { it.size }}")
                    try {
                        delegate.createAdapter(configuration).also {
                            Log.i(videoLogTag, "initialized decoder=$decoder")
                        }
                    } catch (error: Exception) {
                        // This exception comes from the codec adapter, after input has been read.
                        logVideoCodecError("initialization failed decoder=$decoder", error)
                        throw error
                    }
                }
            }

            override fun buildVideoRenderers(
                context: Context, extensionRendererMode: Int,
                mediaCodecSelector: MediaCodecSelector, enableDecoderFallback: Boolean,
                eventHandler: Handler, eventListener: VideoRendererEventListener,
                allowedVideoJoiningTimeMs: Long, out: ArrayList<Renderer>,
            ) {
                if (!verifyHdr10Plus) {
                    super.buildVideoRenderers(context,
                        if (softwareVideo) extensionRendererMode else EXTENSION_RENDERER_MODE_OFF,
                        mediaCodecSelector, softwareVideo && enableDecoderFallback,
                        eventHandler, eventListener, allowedVideoJoiningTimeMs, out)
                    return
                }
                var hdr10PlusCodec: MediaCodec? = null
                val hdr10PlusAdapter = object : SynchronousMediaCodecAdapter.Factory() {
                    override fun createCodec(configuration: MediaCodecAdapter.Configuration): MediaCodec =
                        super.createCodec(configuration).also { hdr10PlusCodec = it }
                }
                val builder = MediaCodecVideoRenderer.Builder(context)
                    .setMediaCodecSelector(mediaCodecSelector)
                    .setEnableDecoderFallback(softwareVideo && enableDecoderFallback)
                    .setAllowedJoiningTimeMs(allowedVideoJoiningTimeMs)
                    .setEventHandler(eventHandler)
                    .setEventListener(eventListener)
                    .setCodecAdapterFactory { configuration ->
                        // The original Format can still carry the Dolby profile.
                        // Configure the alternate decoder for its HDR10+ profile.
                        val mime = checkNotNull(hdr10PlusMime)
                        configuration.mediaFormat.setInteger(
                            MediaFormat.KEY_PROFILE, hdr10PlusProfile(mime))
                        hdr10PlusAdapter.createAdapter(configuration)
                    }
                out.add(object : MediaCodecVideoRenderer(builder) {
                    override fun renderOutputBufferV21(
                        codec: MediaCodecAdapter, index: Int,
                        presentationTimeUs: Long, releaseTimeNs: Long,
                    ) {
                        if (hdr10PlusMime != null && !frameHdr10Plus) {
                            // HDR10+ is associated with the output buffer, not
                            // necessarily the codec's stream-wide output format.
                            val hasMetadata = runCatching {
                                val output = hdr10PlusCodec?.getOutputFormat(index)
                                    ?: return@runCatching false
                                output.getInteger(MediaFormat.KEY_COLOR_TRANSFER) ==
                                    MediaFormat.COLOR_TRANSFER_ST2084 &&
                                    output.getInteger(MediaFormat.KEY_COLOR_STANDARD) ==
                                    MediaFormat.COLOR_STANDARD_BT2020 &&
                                    output.getByteBuffer(MediaFormat.KEY_HDR10_PLUS_INFO)
                                        ?.hasRemaining() == true
                            }.getOrDefault(false)
                            super.renderOutputBufferV21(codec, index, presentationTimeUs, releaseTimeNs)
                            if (hasMetadata) {
                                frameHdr10Plus = true
                                main.post { publish() }
                            }
                        } else {
                            super.renderOutputBufferV21(codec, index, presentationTimeUs, releaseTimeNs)
                        }
                    }
                })
            }

            override fun buildAudioSink(
                context: Context, enableFloatOutput: Boolean,
                enableAudioOutputPlaybackParams: Boolean,
            ): AudioSink? = super.buildAudioSink(
                context, enableFloatOutput, enableAudioOutputPlaybackParams,
            )?.let { sink ->
                MobileRouteAudioSink(sink, hdmiAudio) {
                    preferHdmiAudio && audioAtNormalRate
                }.also { audioOutputSink = it }
            }

            override fun buildTextRenderers(
                context: Context, output: TextOutput, outputLooper: Looper,
                extensionRendererMode: Int, out: ArrayList<Renderer>,
            ) {
                super.buildTextRenderers(context, output, outputLooper, extensionRendererMode, out)
                out.add(TextRenderer(TextOutput { group ->
                    if (!disposed && secondaryCaption == null &&
                        embeddedSecondaryGroup != null &&
                        embeddedSecondaryGroup == textSelector.activeSecondaryId) {
                        secondaryView.setCues(topCues(group.cues))
                    }
                }, outputLooper))
            }
        }
            // Use the system renderer first. The official FFmpeg extension
            // supplies PCM when the current device/route cannot play a track.
            .setExtensionRendererMode(DefaultRenderersFactory.EXTENSION_RENDERER_MODE_ON)
            .setEnableDecoderFallback(softwareVideo)
            .setMediaCodecSelector { mime, secure, tunnel ->
                val candidates = MediaCodecSelector.DEFAULT.getDecoderInfos(mime, secure, tunnel)
                val hdr10Plus = hdr10PlusMime
                val eligible = if (hdr10Plus != null && mime.startsWith("video/")) {
                    if (mime != hdr10Plus) emptyList() else candidates.filter { codec ->
                        (if (softwareVideo) codec.softwareOnly && !codec.hardwareAccelerated
                        else codec.hardwareAccelerated) && codec.profileLevels.any { level ->
                            level.profile == hdr10PlusProfile(mime)
                        }
                    }
                } else if ((strictSurface || softwareVideo) && mime.startsWith("video/")) {
                    candidates.asSequence().filter { codec ->
                        (if (softwareVideo) codec.softwareOnly && !codec.hardwareAccelerated
                        else codec.hardwareAccelerated) &&
                            (!expectHdr10Base || mime != MimeTypes.VIDEO_H265 ||
                                codec.profileLevels.any { it.profile in hevcMain10Profiles }) &&
                            (mime != MimeTypes.VIDEO_DOLBY_VISION ||
                                (expectedProfile != null &&
                                    codec.profileLevels.any { it.profile == expectedProfile }))
                    }.toList()
                } else if (expectHdr10Base && mime == MimeTypes.VIDEO_DOLBY_VISION) {
                    // Media3 knows the alternate HEVC MIME for DV Profile 8.
                    // Do not select a native Dolby decoder for this route.
                    emptyList()
                } else if (expectHdr10Base && mime == MimeTypes.VIDEO_H265) {
                    candidates.filter { codec -> codec.hardwareAccelerated &&
                        codec.profileLevels.any { it.profile in hevcMain10Profiles } }
                } else if (mime != MimeTypes.VIDEO_DOLBY_VISION) candidates else {
                    val expected = expectedProfile
                    candidates.filter { codec ->
                        expected != null && codec.hardwareAccelerated &&
                            codec.profileLevels.any { it.profile == expected }
                    }
                }
                if (diagnoseVideo && mime.startsWith("video/")) {
                    val reported = candidates.map { codec ->
                        "${codec.name}:hardware=${codec.hardwareAccelerated}" +
                            ":software=${codec.softwareOnly}:vendor=${codec.vendor}"
                    }
                    Log.i(videoLogTag, "selector mime=$mime secure=$secure tunnel=$tunnel" +
                        " candidates=$reported" +
                        " eligible=${eligible.map { it.name }}")
                }
                eligible
            },
    ).setTrackSelector(textSelector).build()
    private val view = PlayerView(context).apply {
        useController = false
        setShowBuffering(PlayerView.SHOW_BUFFERING_NEVER)
        resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FIT
        keepScreenOn = true
        if (Build.VERSION.SDK_INT >= 34) {
            (videoSurfaceView as? SurfaceView)?.setSurfaceLifecycle(
                SurfaceView.SURFACE_LIFECYCLE_FOLLOWS_ATTACHMENT,
            )
        }
        player = this@DolbyMediaSurface.player
        subtitleView?.apply {
            if (context.getSystemService(CaptioningManager::class.java)?.isEnabled == true) {
                setUserDefaultStyle()
            } else {
                setStyle(CaptionStyleCompat(
                    Color.WHITE, Color.TRANSPARENT, Color.TRANSPARENT,
                    CaptionStyleCompat.EDGE_TYPE_OUTLINE, Color.BLACK, null,
                ))
            }
        }
    }
    private val frame = FrameLayout(context).apply {
        val fill = FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT,
        )
        addView(view, fill)
        addView(primaryTextView, FrameLayout.LayoutParams(fill).apply { gravity = Gravity.CENTER })
        addView(secondaryView, FrameLayout.LayoutParams(fill))
        // Size and center the dialogue layer to the fitted video so its
        // bottom padding is measured inside the picture, not the black bar.
        val fit = View.OnLayoutChangeListener { _, _, _, _, _, _, _, _, _ ->
            val surface = view.videoSurfaceView
            if (surface != null && surface.width > 0 && surface.height > 0) {
                primaryTextView.fitVideoHeight(surface.height)
                secondaryView.fitVideoHeight(surface.height)
                val params = primaryTextView.layoutParams
                if (params.width != surface.width || params.height != surface.height) {
                    params.width = surface.width
                    params.height = surface.height
                    primaryTextView.layoutParams = params
                }
            }
        }
        addOnLayoutChangeListener(fit)
        view.videoSurfaceView?.addOnLayoutChangeListener(fit)
    }
    private var hasDialogue = false
    private var hasBitmapCaption = false
    private var hdrPicture = false
    private val hdrDialogueLayer = if (Build.VERSION.SDK_INT >= 34) {
        (view.videoSurfaceView as? SurfaceView)?.let { surface ->
            HdrDialogueLayer(surface, primaryTextView) {
                !disposed && hasDialogue && hdrPicture && !primaryTextView.usesSystemCaptions()
            }
        }
    } else null

    private fun shownDolby() =
        firstFrame && inputMime == MimeTypes.VIDEO_DOLBY_VISION && nativeDolbyDecoder

    private fun displaysHdrPicture(verifiedTransfer: Int? = frameOutputTransfer): Boolean {
        if (Build.VERSION.SDK_INT < 24 || !firstFrame) return false
        val types = view.display?.hdrCapabilities?.supportedHdrTypes ?: return false
        if (shownDolby() && Display.HdrCapabilities.HDR_TYPE_DOLBY_VISION in types) return true
        if (processingSdr && !pqShown) return false
        // Prefer the decoder's frame format. Some decoders do not report a
        // transfer, so use Media3's input color info only when it's absent.
        val transfer = if (pqShown) MediaFormat.COLOR_TRANSFER_ST2084
            else verifiedTransfer ?: inputCaptionTransfer
        return when (transfer) {
            MediaFormat.COLOR_TRANSFER_ST2084 ->
                Display.HdrCapabilities.HDR_TYPE_HDR10 in types ||
                    Display.HdrCapabilities.HDR_TYPE_HDR10_PLUS in types
            MediaFormat.COLOR_TRANSFER_HLG -> Display.HdrCapabilities.HDR_TYPE_HLG in types
            else -> false
        }
    }

    private fun updateHdrDialogue(verifiedTransfer: Int? = frameOutputTransfer) {
        val hdr = displaysHdrPicture(verifiedTransfer)
        if (hdrPicture == hdr) return
        hdrPicture = hdr
        if (Build.VERSION.SDK_INT >= 34) hdrDialogueLayer?.schedule()
    }

    private fun setDialogueCues(cues: List<Cue>, bitmapInPlayerView: Boolean = false) {
        hasBitmapCaption = bitmapInPlayerView
        hasDialogue = cues.any { it.text?.isNotBlank() == true }
        primaryTextView.setCues(cues)
        if (Build.VERSION.SDK_INT >= 34) hdrDialogueLayer?.schedule()
    }

    private var prepared = false
    private var disposed = false
    private var firstFrame = false
    // Frame metadata arrives on Media3's playback thread, not the UI thread.
    @Volatile private var frameOutputTransfer: Int? = null
    @Volatile private var frameOutputStandard: Int? = null
    private var inputCaptionTransfer: Int? = null
    private var videoDecoderName: String? = null
    private var videoDecoderHardware: Boolean? = null
    private var videoFrameRate: Float? = null
    private var inputMime: String? = null
    private var nativeDolbyDecoder = false
    private var audio = emptyList<Choice>()
    private var hasAudio = false
    private var audioFailureSent = false
    private var manualAudioOff = false
    private var preserveOriginalTracks = false
    private var subtitleRetried = false
    private var videoUnsupportedSent = false
    private var audioRetried = false
    private var openGeneration = 0
    private var foreground = true
    private var usingLanRelay = false
    @Volatile private var unmutedOnce = false
    private var networkRetryUsed = false
    private var recoverPosition: Long? = null
    private var repreparePending = false
    private var recoveryJob: Runnable? = null
    private var recoveryTimeout: Runnable? = null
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
                    else -> if (f.sampleMimeType?.startsWith("audio/") == true) {
                        f.sampleMimeType?.substringAfter('/')
                    } else media3TextMime(f)?.substringAfter('/')
                },
                "channels" to f.channelCount.takeIf { it > 0 },
                "sampleRate" to f.sampleRate.takeIf { it > 0 },
                "bitrate" to f.bitrate.takeIf { it > 0 },
                "selected" to group.isTrackSelected(index),
                "secondaryText" to (group.length == 1 && isSecondaryText(f)),
            )
        }
    }

    private fun playbackAudioAttributes(context: Context): AudioAttributes {
        val defaults = AudioAttributes.DEFAULT
        if (Build.VERSION.SDK_INT < 33 || Build.DEVICE != "jinghu" ||
            !Build.MANUFACTURER.equals("Xiaomi", ignoreCase = true)) return defaults

        // On jinghu the speaker spatializer can invalidate a prefilled AudioTrack
        // twice during seek. Keep the decoded channels and opt out on this route.
        val route = runCatching {
            context.getSystemService(AudioManager::class.java)
                ?.getAudioDevicesForAttributes(defaults.platformAudioAttributes)
                ?.singleOrNull()?.type
        }.getOrNull()
        return when (route) {
            AudioDeviceInfo.TYPE_BUILTIN_SPEAKER, AudioDeviceInfo.TYPE_BUILTIN_SPEAKER_SAFE ->
                defaults.buildUpon().setSpatializationBehavior(C.SPATIALIZATION_BEHAVIOR_NEVER).build()
            else -> defaults
        }
    }

    init {
        player.setHandleAudioBecomingNoisy(true)
        player.setVideoFrameMetadataListener { _, _, _, output ->
            // Use the actual MediaCodec frame format, not the Media3 input
            // Format, device capability list or Jellyfin's media tags.
            frameOutputTransfer = output?.let {
                if (it.containsKey(MediaFormat.KEY_COLOR_TRANSFER)) {
                    runCatching { it.getInteger(MediaFormat.KEY_COLOR_TRANSFER) }.getOrNull()
                } else null
            }
            frameOutputStandard = output?.let {
                if (it.containsKey(MediaFormat.KEY_COLOR_STANDARD)) {
                    runCatching { it.getInteger(MediaFormat.KEY_COLOR_STANDARD) }.getOrNull()
                } else null
            }
            if (processingSdr) {
                val transfer = frameOutputTransfer
                if (transfer != null && transfer != MediaFormat.COLOR_TRANSFER_SDR_VIDEO) {
                    pqBridge?.revokeSdr()
                    main.post { failPq() }
                } else if (sdrInputExplicitlyTagged) {
                    pqBridge?.confirmSdr()
                }
            }
        }
        player.addAnalyticsListener(object : AnalyticsListener {
            override fun onVideoInputFormatChanged(
                eventTime: AnalyticsListener.EventTime,
                format: Format,
                decoderReuseEvaluation: androidx.media3.exoplayer.DecoderReuseEvaluation?,
            ) {
                inputMime = format.sampleMimeType
                inputCaptionTransfer = when (format.colorInfo?.colorTransfer) {
                    C.COLOR_TRANSFER_ST2084 -> MediaFormat.COLOR_TRANSFER_ST2084
                    C.COLOR_TRANSFER_HLG -> MediaFormat.COLOR_TRANSFER_HLG
                    else -> null
                }
                alternativeInputMime = MediaCodecUtil.getAlternativeCodecMimeType(format)
                if (diagnoseVideo) {
                    Log.i(videoLogTag, "input mime=$inputMime size=${format.width}x${format.height}" +
                        " fps=${format.frameRate} csdBytes=${format.initializationData.map { it.size }}")
                }
                // Renderer initialization and input-format callbacks can arrive
                // in either order. Recheck once both decoder and MIME are known.
                if (softwareVideo) {
                    videoDecoderHardware = videoDecoderName
                        ?.takeIf { confirmsSoftwareDecoder(it) }
                        ?.let { false }
                }
                videoFrameRate = format.frameRate.takeIf { it.isFinite() && it > 0f }
                if (processingSdr) {
                    val color = format.colorInfo
                    sdrInputExplicitlyTagged = color != null &&
                        color.colorSpace == C.COLOR_SPACE_BT709 &&
                        (color.colorTransfer == C.COLOR_TRANSFER_SDR ||
                            color.colorTransfer == C.COLOR_TRANSFER_GAMMA_2_2)
                    if (!sdrInputExplicitlyTagged) {
                        pqBridge?.revokeSdr()
                        if (color != null) failPq()
                    }
                }
                publish()
            }

            override fun onAudioDecoderInitialized(
                eventTime: AnalyticsListener.EventTime, decoderName: String,
                initializedTimestampMs: Long, initializationDurationMs: Long,
            ) {
                if (diagnoseVideo) Log.i(videoLogTag, "audio decoder=$decoderName")
            }

            override fun onVideoDecoderInitialized(
                eventTime: AnalyticsListener.EventTime,
                decoderName: String,
                initializedTimestampMs: Long,
                initializationDurationMs: Long,
            ) {
                videoDecoderName = decoderName
                videoDecoderHardware = if (softwareVideo) {
                    if (confirmsSoftwareDecoder(decoderName)) false else null
                } else runCatching {
                    sequenceOf(inputMime, MimeTypes.VIDEO_DOLBY_VISION, MimeTypes.VIDEO_H265,
                        MimeTypes.VIDEO_H264, MimeTypes.VIDEO_VP9, MimeTypes.VIDEO_AV1)
                        .filterNotNull().distinct()
                        .flatMap { mime ->
                            MediaCodecSelector.DEFAULT.getDecoderInfos(mime, false, false).asSequence()
                        }
                        .firstOrNull { it.name == decoderName }
                        ?.hardwareAccelerated
                }.getOrNull()
                nativeMain10Decoder = expectHdr10Base && runCatching {
                    MediaCodecSelector.DEFAULT.getDecoderInfos(MimeTypes.VIDEO_H265, false, false)
                        .any { codec -> codec.name == decoderName &&
                            (if (softwareVideo) codec.softwareOnly && !codec.hardwareAccelerated
                            else codec.hardwareAccelerated) &&
                            codec.profileLevels.any { it.profile in hevcMain10Profiles } }
                }.getOrDefault(false)
                nativeDolbyDecoder = !expectHdr10Base && runCatching {
                    MediaCodecSelector.DEFAULT
                        .getDecoderInfos(MimeTypes.VIDEO_DOLBY_VISION, false, false)
                        .any { codec ->
                            codec.name == decoderName &&
                                (if (softwareVideo) codec.softwareOnly && !codec.hardwareAccelerated
                                else codec.hardwareAccelerated) &&
                                codec.profileLevels.any { it.profile == expectedProfile }
                        }
                }.getOrDefault(false)
                publish()
            }
            override fun onVideoCodecError(
                eventTime: AnalyticsListener.EventTime, videoCodecError: Exception,
            ) {
                if (diagnoseVideo) {
                    logVideoCodecError("video codec error decoder=$videoDecoderName", videoCodecError)
                }
            }
        })
        player.addListener(object : Player.Listener {
            override fun onCues(cueGroup: CueGroup) {
                if (primaryCaption != null) return
                val cues = cueGroup.cues
                // The dialogue view is fitted to the video and retains each
                // Cue's position, so positioned text can also use the HDR layer.
                // Keep mixed and bitmap groups in the original PlayerView.
                val dialogue = cues.isNotEmpty() && cues.all { it.text != null }
                view.subtitleView?.visibility = if (dialogue) View.INVISIBLE else View.VISIBLE
                setDialogueCues(
                    if (dialogue) cues else emptyList(),
                    bitmapInPlayerView = cues.any { it.bitmap != null },
                )
            }
            override fun onEvents(player: Player, events: Player.Events) {
                renderExternal()
                publish()
            }
            override fun onRenderedFirstFrame() {
                firstFrame = true
                if (diagnoseVideo) {
                    Log.i(videoLogTag, "first frame decoder=$videoDecoderName mime=$inputMime")
                }
                publish()
            }
            override fun onTracksChanged(tracks: Tracks) {
                val videoGroups = tracks.groups.filter { it.type == C.TRACK_TYPE_VIDEO }
                if (diagnoseVideo) {
                    val formats = videoGroups.flatMap { group ->
                        (0 until group.length).map { index ->
                            "${group.getTrackFormat(index).sampleMimeType}" +
                                ":supported=${group.isTrackSupported(index)}" +
                                ":selected=${group.isTrackSelected(index)}"
                        }
                    }
                    Log.i(videoLogTag, "video tracks=$formats")
                }
                if (strictSurface && !videoUnsupportedSent) {
                    // FORMAT_EXCEEDS_CAPABILITIES is advisory. A selected hardware
                    // track can still render (e.g. HEVC Main10 tagged L183).
                    // Keep the normal first-frame, output and timeout checks.
                    val playable = videoGroups.any { group ->
                        group.isSupported || (!softwareVideo && (0 until group.length).any { index ->
                            group.isTrackSelected(index) && group.isTrackSupported(index, true)
                        })
                    }
                    if (videoGroups.isNotEmpty() && !playable) {
                        videoUnsupportedSent = true
                        channel.invokeMethod("failure", "videoDecoder")
                    }
                }
                audio = choices(tracks, C.TRACK_TYPE_AUDIO)
                text = choices(tracks, C.TRACK_TYPE_TEXT)
                if (embeddedSecondaryGroup != null &&
                    embeddedSecondaryGroup == textSelector.activePrimaryId) {
                    setEmbeddedSecondary(null)
                }
                hasAudio = tracks.groups.any { it.type == C.TRACK_TYPE_AUDIO }
                if (hasAudio && audio.isEmpty() && !manualAudioOff) {
                    if (!keepOriginalWithoutTrack(C.TRACK_TYPE_AUDIO, false)) reportAudioFailure()
                }
                publish()
            }
            override fun onPlayerError(error: PlaybackException) {
                if (error is ExoPlaybackException &&
                    error.type == ExoPlaybackException.TYPE_RENDERER &&
                    (error.rendererFormat?.sampleMimeType?.startsWith("audio/") == true ||
                        error.rendererName?.contains("AudioRenderer") == true)) {
                    if (preserveOriginalTracks) {
                        if (!retryPcmOutput() && !tryAlternateAudio(error.rendererFormat) &&
                            !keepOriginalWithoutTrack(C.TRACK_TYPE_AUDIO, true)) reportAudioFailure()
                    } else if (strictSurface ||
                        (!retryPcmOutput() && !tryAlternateAudio(error.rendererFormat))) reportAudioFailure()
                    return
                }
                if (error is ExoPlaybackException &&
                    error.type == ExoPlaybackException.TYPE_RENDERER &&
                    (error.rendererFormat?.sampleMimeType?.let { MimeTypes.isText(it) } == true ||
                        error.rendererName == "TextRenderer") &&
                    keepOriginalWithoutTrack(C.TRACK_TYPE_TEXT, true)) return
                val causes = generateSequence(error.cause) { it.cause }.take(8).toList()
                val status = causes.filterIsInstance<HttpDataSource.InvalidResponseCodeException>()
                    .firstOrNull()?.responseCode
                val refused = causes.any { it is SSLException || it is SecurityException }
                val transient = !refused && (error.errorCode in setOf(
                    PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED,
                    PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_TIMEOUT,
                ) || (!usingLanRelay && status != null && status in setOf(408, 502, 503, 504)))
                val kind = when {
                    transient -> "network"
                    refused || status != null -> "source"
                    causes.any { it is ParserException || isConfirmedExtractorFailure(it) } ||
                        error.errorCode in PlaybackException.ERROR_CODE_PARSING_CONTAINER_MALFORMED..
                            PlaybackException.ERROR_CODE_PARSING_MANIFEST_UNSUPPORTED -> "mediaFormat"
                    error.errorCode in PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED..
                            PlaybackException.ERROR_CODE_IO_READ_POSITION_OUT_OF_RANGE -> "source"
                    error.errorCode in setOf(
                        PlaybackException.ERROR_CODE_DECODER_INIT_FAILED,
                        PlaybackException.ERROR_CODE_DECODER_QUERY_FAILED,
                        PlaybackException.ERROR_CODE_DECODING_FAILED,
                        PlaybackException.ERROR_CODE_DECODING_FORMAT_EXCEEDS_CAPABILITIES,
                        PlaybackException.ERROR_CODE_DECODING_FORMAT_UNSUPPORTED,
                    ) && (error !is ExoPlaybackException ||
                        error.rendererFormat?.sampleMimeType?.startsWith("video/") == true ||
                        error.rendererName?.contains("VideoRenderer") == true) -> "videoDecoder"
                    else -> "decoder"
                }
                if (diagnoseVideo) {
                    Log.w(videoLogTag, "playback error code=${error.errorCodeName} kind=$kind" +
                        " decoder=$videoDecoderName mime=$inputMime firstFrame=$firstFrame" +
                        " causes=${causes.map { it.javaClass.name }}")
                }
                if (kind == "network" && retryNetworkOnce()) return
                cancelRecovery()
                channel.invokeMethod("failure", kind)
                publish()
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
                        val relay = call.argument<Boolean>("lanRelay") == true
                        if (relay) {
                            require(url.scheme == "http" && url.host == "127.0.0.1" &&
                                url.port in 1..65535 && url.userInfo == null &&
                                url.encodedQuery == null && url.fragment == null &&
                                Regex("^/media/[a-f0-9]{48}$").matches(url.encodedPath.orEmpty()))
                        } else {
                            require(url.scheme == "https" && !url.host.isNullOrEmpty() &&
                                url.userInfo == null)
                        }
                        closePq()
                        strictSurface = call.argument<Boolean>("strictSurface") == true
                        processingSdr = strictSurface && call.argument<Boolean>("sdrToHdr") == true
                        expectedTransfer = when (call.argument<String>("expectedTransfer")) {
                            "pq" -> MediaFormat.COLOR_TRANSFER_ST2084
                            "hlg" -> MediaFormat.COLOR_TRANSFER_HLG
                            "sdr" -> MediaFormat.COLOR_TRANSFER_SDR_VIDEO
                            else -> null
                        }
                        preserveOriginalTracks = call.argument<Boolean>("originalLocalTracks") == true
                        subtitleRetried = false
                        videoUnsupportedSent = false
                        pqFailed = false
                        pqShown = false
                        sdrInputExplicitlyTagged = false
                        diagnoseVideo = call.argument<Boolean>("diagnoseVideo") == true
                        val audioAttributes = playbackAudioAttributes(context)
                        player.setAudioAttributes(audioAttributes, true)
                        if (diagnoseVideo) Log.i(videoLogTag, "open softwareVideo=$softwareVideo" +
                            " spatializationBehavior=${audioAttributes.spatializationBehavior}")
                        expectHdr10Base = call.argument<Boolean>("hdr10Base") == true
                        hdr10PlusMime = when (call.argument<String>("hdr10PlusCodec")) {
                            "hevc" -> MimeTypes.VIDEO_H265
                            "av1" -> MimeTypes.VIDEO_AV1
                            else -> null
                        }
                        require(verifyHdr10Plus == (hdr10PlusMime != null))
                        expectedProfile = if (expectHdr10Base || processingSdr) null else when (call.argument<Int>("dvProfile")) {
                            4 -> CodecProfileLevel.DolbyVisionProfileDvheDtr
                            5 -> CodecProfileLevel.DolbyVisionProfileDvheStn
                            7 -> CodecProfileLevel.DolbyVisionProfileDvheDtb
                            8 -> CodecProfileLevel.DolbyVisionProfileDvheSt
                            10 -> CodecProfileLevel.DolbyVisionProfileDvav110
                            null -> if (strictSurface) null else error("Unverified Dolby Vision profile")
                            else -> error("Unverified Dolby Vision profile")
                        }
                        val headers = call.argument<Map<String, String>>("headers") ?: emptyMap()
                        require(!relay || headers.isEmpty())
                        val connection = when {
                            relay -> loopbackHttp
                            headers.isEmpty() -> anonymousHttps
                            else -> http
                        }
                        val upstream = OkHttpDataSource.Factory(connection)
                            .setDefaultRequestProperties(headers)
                        val media = MediaItem.fromUri(url)
                        openGeneration++
                        cancelRecovery()
                        networkRetryUsed = false
                        unmutedOnce = false
                        usingLanRelay = relay
                        preferHdmiAudio = call.argument<Boolean>("hdmiAudio") == true
                        audioAtNormalRate = true
                        player.setPlaybackSpeed(1f)
                        pcmRetried = false
                        clearCaptions()
                        prepared = true
                        hasAudio = false
                        audio = emptyList()
                        text = emptyList()
                        manualAudioOff = false
                        audioRetried = false
                        audioFailureSent = false
                        player.trackSelectionParameters = player.trackSelectionParameters.buildUpon()
                            .clearOverridesOfType(C.TRACK_TYPE_AUDIO)
                            .clearOverridesOfType(C.TRACK_TYPE_TEXT)
                            .setTrackTypeDisabled(C.TRACK_TYPE_AUDIO, false)
                            .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false)
                            .build()
                        firstFrame = false
                        frameOutputTransfer = null
                        inputCaptionTransfer = null
                        frameOutputStandard = null
                        frameHdr10Plus = false
                        videoDecoderName = null
                        videoDecoderHardware = null
                        videoFrameRate = null
                        inputMime = null
                        alternativeInputMime = null
                        nativeDolbyDecoder = false
                        nativeMain10Decoder = false
                        updateHdrDialogue()
                        // Muted until Flutter verifies the actual Dolby decoder.
                        player.volume = 0f
                        val start = call.argument<Number>("start")?.toLong() ?: 0L
                        val play = call.argument<Boolean>("play") == true
                        val startPlayer = {
                            val mediaSource = ProgressiveMediaSource.Factory(upstream, AviRecordExtractorsFactory())
                                .setLoadErrorHandlingPolicy(object : DefaultLoadErrorHandlingPolicy() {
                                    override fun getRetryDelayMsFor(info: LoadErrorHandlingPolicy.LoadErrorInfo): Long {
                                        val readFailed = generateSequence<Throwable>(info.exception) { it.cause }
                                            .take(8).any { cause ->
                                                cause is SSLException || cause is SecurityException ||
                                                    cause is DataSourceException &&
                                                    cause.reason in PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED..
                                                        PlaybackException.ERROR_CODE_IO_READ_POSITION_OUT_OF_RANGE
                                            }
                                        return if (!unmutedOnce && readFailed) C.TIME_UNSET
                                            else super.getRetryDelayMsFor(info)
                                    }
                                })
                                .createMediaSource(media)
                            player.setMediaSource(mediaSource, start)
                            player.prepare()
                            player.playWhenReady = play
                        }
                        val videoSurface = view.videoSurfaceView as? SurfaceView
                        if (strictSurface && videoSurface == null) {
                            channel.invokeMethod("failure", "surface")
                            result.success(null)
                            return@setMethodCallHandler
                        }
                        if (processingSdr) {
                            attachPq(requireNotNull(videoSurface),
                                call.argument<Boolean>("pictureProcessing") == true, startPlayer)
                        } else {
                            if (strictSurface) player.setVideoSurfaceView(requireNotNull(videoSurface))
                            startPlayer()
                        }
                        main.removeCallbacks(tick)
                        main.post(tick)
                    }
                    "play" -> player.play()
                    "pause" -> player.pause()
                    "foreground" -> {
                        foreground = call.argument<Boolean>("value") == true
                        if (!foreground) {
                            suspendRecoveryTimers()
                        } else if (repreparePending) {
                            scheduleReprepare()
                        } else if (recoverPosition != null) {
                            scheduleRecoveryTimeout()
                        }
                    }
                    "stop" -> {
                        openGeneration++
                        prepared = false
                        cancelRecovery()
                        clearCaptions()
                        player.stop()
                    }
                    "unmute" -> {
                        unmutedOnce = true
                        if (recoverPosition == null) player.volume = 1f
                    }
                    "seek" -> player.seekTo(call.argument<Number>("position")?.toLong() ?: 0L)
                    "speed" -> {
                        val rate = (call.argument<Double>("value") ?: 1.0).coerceIn(.5, 2.0).toFloat()
                        audioAtNormalRate = rate == 1f
                        if (!audioAtNormalRate && audioOutputSink?.attemptedEncoded == true) {
                            preferHdmiAudio = false
                            textSelector.refreshAudioOutput()
                        }
                        player.setPlaybackSpeed(rate)
                    }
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
                    "subtitle" -> {
                        val target = call.argument<String>("track")
                        require(target == "no" || target == "auto" || text.any { it.id == target })
                        primaryCaptionRevision++
                        primaryCaption = null
                        view.subtitleView?.visibility = View.VISIBLE
                        shownPrimary = emptyList()
                        setDialogueCues(emptyList())
                        val chosen = text.firstOrNull { it.id == target }?.group?.mediaTrackGroup?.id
                        if (chosen != null && chosen == embeddedSecondaryGroup) {
                            setEmbeddedSecondary(null)
                        }
                        select(text, C.TRACK_TYPE_TEXT, target)
                    }
                    "secondarySubtitle" -> {
                        val target = call.argument<String>("track")
                        val choice = text.firstOrNull { it.id == target }
                        val group = choice?.group?.mediaTrackGroup?.id
                        require(target == "no" || (choice != null && choice.group.length == 1 &&
                            isSecondaryText(choice.group.getTrackFormat(choice.index)) &&
                            group != textSelector.activePrimaryId))
                        secondaryCaptionRevision++
                        secondaryCaption = null
                        setEmbeddedSecondary(group)
                    }
                    "externalSubtitle" -> {
                        setExternal(
                            call.argument<Boolean>("secondary") == true,
                            call.argument<ByteArray>("data") ?: error("No subtitle data"),
                            call.argument<String>("format") ?: error("No subtitle format"),
                            result,
                        )
                        return@setMethodCallHandler
                    }
                    "shutdown" -> close()
                    else -> {
                        result.notImplemented()
                        return@setMethodCallHandler
                    }
                }
                result.success(null)
            } catch (error: Exception) {
                Log.w(videoLogTag, "operation=${call.method} failed type=${error.javaClass.simpleName}")
                result.error("dolby_playback_failed", "Unable to perform Dolby playback operation", null)
            }
        }
    }

    private fun attachPq(
        surfaceView: SurfaceView, pictureProcessing: Boolean, startPlayer: () -> Unit,
    ) {
        player.clearVideoSurfaceView(surfaceView)
        val holder = surfaceView.holder
        val generation = openGeneration
        val callback = object : SurfaceHolder.Callback {
            override fun surfaceCreated(holder: SurfaceHolder) {
                if (disposed || generation != openGeneration || pqFailed ||
                    pqBridge != null || !holder.surface.isValid) return
                val display = surfaceView.display
                if (display == null) {
                    failPq()
                    return
                }
                pqBridge = SdrPqBridge(
                    output = holder.surface,
                    display = display,
                    pictureProcessing = pictureProcessing,
                    onInput = { input ->
                        if (!disposed && generation == openGeneration && !pqFailed) {
                            player.setVideoSurface(input)
                            startPlayer()
                        }
                    },
                    onFirstPqFrame = {
                        if (!disposed && generation == openGeneration && !pqFailed) {
                            pqShown = true
                            publish()
                        }
                    },
                    onFailure = { if (generation == openGeneration) failPq() },
                )
            }

            override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {
                // The bridge queries the current EGL width and height per frame.
            }

            override fun surfaceDestroyed(holder: SurfaceHolder) {
                if (generation == openGeneration && !disposed) failPq()
            }
        }
        pqHolderCallback = callback
        holder.addCallback(callback)
        if (holder.surface.isValid) callback.surfaceCreated(holder)
    }

    private fun isConfirmedExtractorFailure(error: Throwable): Boolean {
        val cause = (error as? Loader.UnexpectedLoaderException)?.cause ?: return false
        return (cause is IllegalArgumentException || cause is IllegalStateException) &&
            cause.stackTrace.any { it.className.startsWith("androidx.media3.extractor.") }
    }

    private fun failPq() {
        if (!processingSdr || pqFailed || disposed) return
        pqFailed = true
        pqShown = false
        player.pause()
        closePq()
        channel.invokeMethod("failure", "hdrProcessing")
    }

    private fun closePq() {
        pqHolderCallback?.let {
            (view.videoSurfaceView as? SurfaceView)?.holder?.removeCallback(it)
        }
        pqHolderCallback = null
        val bridge = pqBridge
        pqBridge = null
        if (bridge != null) {
            player.clearVideoSurface()
            bridge.close()
        }
    }

    private fun suspendRecoveryTimers() {
        recoveryJob?.let(main::removeCallbacks)
        recoveryTimeout?.let(main::removeCallbacks)
        recoveryJob = null
        recoveryTimeout = null
    }

    private fun cancelRecovery() {
        suspendRecoveryTimers()
        recoverPosition = null
        repreparePending = false
    }

    private fun retryNetworkOnce(): Boolean {
        if (!prepared || disposed || !unmutedOnce || networkRetryUsed) return false
        networkRetryUsed = true
        recoverPosition = player.currentPosition.coerceAtLeast(0L)
        repreparePending = true
        firstFrame = false
        frameOutputTransfer = null
        frameOutputStandard = null
        frameHdr10Plus = false
        player.volume = 0f
        scheduleReprepare()
        publish()
        return true
    }

    private fun scheduleReprepare() {
        if (!foreground || !repreparePending || recoveryJob != null) return
        val generation = openGeneration
        val task = Runnable {
            recoveryJob = null
            val position = recoverPosition ?: return@Runnable
            if (disposed || !prepared || !foreground ||
                generation != openGeneration || !repreparePending) return@Runnable
            repreparePending = false
            // Preserve the same MediaSource, audio/text overrides and current
            // playWhenReady. Never force playback if the user pressed Pause.
            player.seekTo(position)
            player.prepare()
            scheduleRecoveryTimeout()
        }
        recoveryJob = task
        // onPlayerError is delivered immediately before STATE_IDLE.
        main.postDelayed(task, 650L)
    }

    private fun scheduleRecoveryTimeout() {
        if (!foreground || recoveryTimeout != null || recoverPosition == null) return
        val generation = openGeneration
        val task = Runnable {
            if (prepared && !disposed && generation == openGeneration && recoverPosition != null) {
                cancelRecovery()
                player.pause()
                player.stop()
                channel.invokeMethod("failure", "network")
                publish()
            }
        }
        recoveryTimeout = task
        main.postDelayed(task, 16_000L)
    }

    private fun topCues(cues: List<Cue>): List<Cue> = cues.filter { it.text != null }
        .mapIndexed { index, cue ->
            cue.buildUpon().setLine(.10f + .07f * index.coerceAtMost(5), Cue.LINE_TYPE_FRACTION)
                .setLineAnchor(Cue.ANCHOR_TYPE_START).build()
        }

    private fun renderExternal() {
        val position = player.currentPosition
        primaryCaption?.let {
            val cues = it.at(position)
            if (cues != shownPrimary) {
                shownPrimary = cues
                setDialogueCues(cues)
            }
        }
        secondaryCaption?.let {
            val cues = it.at(position)
            if (cues != shownSecondary) {
                shownSecondary = cues
                secondaryView.setCues(topCues(cues))
            }
        }
    }

    private fun setEmbeddedSecondary(group: String?) {
        embeddedSecondaryGroup = group
        textSelector.useSecondary(group)
        shownSecondary = emptyList()
        secondaryView.setCues(emptyList())
        publish()
    }

    private fun clearCaptions() {
        primaryCaptionRevision++
        secondaryCaptionRevision++
        primaryCaption = null
        secondaryCaption = null
        embeddedSecondaryGroup = null
        textSelector.useSecondary(null)
        shownPrimary = emptyList()
        shownSecondary = emptyList()
        view.subtitleView?.visibility = View.VISIBLE
        setDialogueCues(emptyList())
        secondaryView.setCues(emptyList())
        main.removeCallbacks(captionClock)
    }

    private fun setExternal(
        secondary: Boolean,
        data: ByteArray,
        format: String,
        result: MethodChannel.Result,
    ) {
        require(prepared && data.size <= Media3ExternalCaption.maxBytes)
        val revision = if (secondary) ++secondaryCaptionRevision else ++primaryCaptionRevision
        captionWorker.execute {
            val parsed = runCatching { Media3ExternalCaption.parse(data, format) }
            main.post {
                val current = if (secondary) secondaryCaptionRevision else primaryCaptionRevision
                if (disposed || !prepared || current != revision) {
                    result.success(false)
                    return@post
                }
                val captions = parsed.getOrNull()
                if (captions == null) {
                    result.error("subtitle_invalid", "Unable to parse the subtitle file", null)
                    return@post
                }
                if (secondary) {
                    setEmbeddedSecondary(null)
                    secondaryCaption = captions
                } else {
                    select(text, C.TRACK_TYPE_TEXT, "no")
                    primaryCaption = captions
                    view.subtitleView?.visibility = View.INVISIBLE
                    shownPrimary = emptyList()
                    setDialogueCues(emptyList())
                }
                renderExternal()
                main.removeCallbacks(captionClock)
                main.post(captionClock)
                result.success(true)
            }
        }
    }

    private fun retryPcmOutput(): Boolean {
        if (!prepared || disposed || pcmRetried ||
            audioOutputSink?.attemptedEncoded != true) return false
        pcmRetried = true
        preferHdmiAudio = false
        val generation = openGeneration
        val position = player.currentPosition.coerceAtLeast(0L)
        main.post {
            if (prepared && !disposed && generation == openGeneration) {
                textSelector.refreshAudioOutput()
                player.seekTo(position)
                player.prepare()
            }
        }
        return true
    }

    private fun keepOriginalWithoutTrack(type: Int, reprepare: Boolean): Boolean {
        if (!preserveOriginalTracks || disposed || !prepared) return false
        val audioType = type == C.TRACK_TYPE_AUDIO
        if (audioType) {
            if (manualAudioOff) return false
            manualAudioOff = true
            audioFailureSent = false
        } else {
            if (subtitleRetried) return false
            subtitleRetried = true
            setEmbeddedSecondary(null)
        }
        val position = player.currentPosition.coerceAtLeast(0L)
        val generation = openGeneration
        main.post {
            if (prepared && !disposed && generation == openGeneration) {
                applySelection(type, true, null)
                if (reprepare) {
                    player.seekTo(position)
                    player.prepare()
                }
                channel.invokeMethod("localTrackNotice", if (audioType) "audio" else "subtitle")
            }
        }
        return true
    }

    private fun reportAudioFailure() {
        if (!prepared || disposed || audioFailureSent) return
        audioFailureSent = true
        if (recoverPosition != null) {
            cancelRecovery()
            if (unmutedOnce) player.volume = 1f
        }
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

    private fun confirmsSoftwareDecoder(name: String): Boolean =
        Media3SoftwareVideo.confirmed(inputMime, name) ||
            Media3SoftwareVideo.confirmed(alternativeInputMime, name)

    private fun publish() {
        if (!prepared || disposed) return
        val window = (view.videoSurfaceView as? SurfaceView)?.holder?.surface
        val surfaceTransfer = if (firstFrame && softwareVideo &&
            videoDecoderName == "libdav1d" && frameOutputTransfer == null &&
            (expectedTransfer == MediaFormat.COLOR_TRANSFER_ST2084 ||
                expectedTransfer == MediaFormat.COLOR_TRANSFER_HLG)) {
            window?.let(Media3SoftwareVideo::hdrSurfaceTransfer)
        } else null
        val verifiedTransfer = frameOutputTransfer ?: surfaceTransfer
        updateHdrDialogue(verifiedTransfer)
        val duration = player.duration.takeIf { it != C.TIME_UNSET } ?: 0L
        val shownDolby = shownDolby()
        val shownHdr10Base = expectHdr10Base && firstFrame && nativeMain10Decoder &&
            (inputMime == MimeTypes.VIDEO_H265 || inputMime == MimeTypes.VIDEO_DOLBY_VISION) &&
            player.videoSize.width > 0 && player.videoSize.height > 0
        val audioReady =
            (player.playbackState == Player.STATE_READY ||
                (player.playbackState == Player.STATE_ENDED && firstFrame &&
                    !hasAudio)) &&
            !audioFailureSent &&
            (!hasAudio || manualAudioOff || audio.any { it.group.isTrackSelected(it.index) })
        val shownHdr10Plus = hdr10PlusMime != null && firstFrame && frameHdr10Plus &&
            view.display?.hdrCapabilities?.supportedHdrTypes
                ?.contains(Display.HdrCapabilities.HDR_TYPE_HDR10_PLUS) == true
        val surfaceReady = strictSurface &&
            (!softwareVideo || videoDecoderHardware == false) &&
            (if (processingSdr) pqShown else firstFrame) &&
            (expectedTransfer == null || verifiedTransfer == expectedTransfer) &&
            player.videoSize.width > 0 && player.videoSize.height > 0
        val recoveredPicture = when {
            hdr10PlusMime != null -> shownHdr10Plus && surfaceReady
            expectHdr10Base -> shownHdr10Base && (!strictSurface || surfaceReady)
            expectedProfile != null -> shownDolby && (!strictSurface || surfaceReady)
            else -> surfaceReady
        }
        if (recoverPosition != null && !repreparePending && recoveredPicture && audioReady) {
            cancelRecovery()
            if (unmutedOnce) player.volume = 1f
        }
        channel.invokeMethod("state", mapOf(
            "playing" to (player.isPlaying && recoverPosition == null),
            "recovering" to (recoverPosition != null),
            "recoveryPosition" to recoverPosition,
            "buffering" to (player.playbackState == Player.STATE_BUFFERING),
            "completed" to (player.playbackState == Player.STATE_ENDED),
            "position" to player.currentPosition.coerceAtLeast(0L),
            "duration" to duration.coerceAtLeast(0L),
            "width" to player.videoSize.width,
            "height" to player.videoSize.height,
            "rate" to player.playbackParameters.speed.toDouble(),
            "dolby" to shownDolby,
            "hdr10Base" to shownHdr10Base,
            "hdr10Plus" to shownHdr10Plus,
            "renderedFirstFrame" to firstFrame,
            "surfaceAvailable" to (window?.isValid == true),
            "surfaceReady" to surfaceReady,
            "videoCodec" to inputMime,
            "videoDecoderName" to videoDecoderName,
            "videoHardware" to videoDecoderHardware,
            "videoSoftwareMode" to softwareVideo,
            "videoFrameRate" to videoFrameRate?.toDouble(),
            "bufferedMs" to player.totalBufferedDuration.takeIf { it >= 0L },
            "videoDroppedBuffers" to player.videoDecoderCounters?.let { counters ->
                counters.ensureUpdated()
                counters.droppedBufferCount
            },
            "decoderTransfer" to if (firstFrame) when (frameOutputTransfer) {
                MediaFormat.COLOR_TRANSFER_ST2084 -> "pq"
                MediaFormat.COLOR_TRANSFER_HLG -> "hlg"
                MediaFormat.COLOR_TRANSFER_SDR_VIDEO -> "sdr"
                else -> null
            } else null,
            "decoderStandard" to if (firstFrame) when (frameOutputStandard) {
                MediaFormat.COLOR_STANDARD_BT2020 -> "bt2020"
                MediaFormat.COLOR_STANDARD_BT709 -> "bt709"
                MediaFormat.COLOR_STANDARD_BT601_NTSC, MediaFormat.COLOR_STANDARD_BT601_PAL -> "bt601"
                else -> null
            } else null,
            "pqSurfaceSubmitted" to (processingSdr && pqShown),
            "captionRendering" to when {
                hasBitmapCaption -> "bitmap"
                !hasDialogue -> "none"
                primaryTextView.usesSystemCaptions() -> "system"
                Build.VERSION.SDK_INT >= 34 && hdrDialogueLayer?.submitted == true -> "hdrPq"
                hdrPicture -> "hdrFallback"
                else -> "text"
            },
            "captionTargetNits" to Media3CaptionPq.whiteNits,
            "outputTransfer" to if (processingSdr) {
                if (pqShown) "pq" else null
            } else if (firstFrame) when (verifiedTransfer) {
                MediaFormat.COLOR_TRANSFER_ST2084 -> "pq"
                MediaFormat.COLOR_TRANSFER_HLG -> "hlg"
                MediaFormat.COLOR_TRANSFER_SDR_VIDEO -> "sdr"
                else -> null
            } else null,
            "audioReady" to audioReady,
            "audio" to audio.map { it.serialize() },
            "audioOutput" to audioOutputSink?.writtenMode,
            "text" to text.map { it.serialize() },
            "secondaryTextId" to text.firstOrNull {
                it.group.mediaTrackGroup.id == textSelector.activeSecondaryId
            }?.id,
        ))
    }

    override fun getView(): View = frame

    private fun close() {
        if (disposed) return
        disposed = true
        cancelRecovery()
        clearCaptions()
        if (Build.VERSION.SDK_INT >= 34) hdrDialogueLayer?.close()
        captionWorker.shutdown()
        main.removeCallbacks(tick)
        closePq()
        view.player = null
        player.release()
        channel.setMethodCallHandler(null)
        http.dispatcher.cancelAll()
    }

    override fun dispose() = close()
}
