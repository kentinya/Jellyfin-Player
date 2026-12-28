package app.jellyfincinema.jellyfin_cinema_mobile

import android.app.Activity
import android.app.ActivityManager
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.media.MediaFormat
import android.os.Build
import android.provider.OpenableColumns
import android.view.Display
import androidx.media3.common.MimeTypes
import androidx.media3.decoder.ffmpeg.FfmpegLibrary
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.ExecutorService
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit

private const val VIDEO_CAPABILITIES_CHANNEL = "app.jellyfincinema/android_video_capabilities"

class MainActivity : FlutterActivity() {
    private var videoPip: VideoPictureInPicture? = null
    private var videoLevels: VideoGestureLevels? = null
    private var videoRefreshRate: VideoRefreshRate? = null

    private var videoAudioFocus: VideoAudioFocus? = null
    // Keep a slow document provider from blocking playback capability probes.
    private val documentReads = boundedWorker("CinemaDocumentRead", 4)
    private val videoProbes = boundedWorker("CinemaVideoProbe", 32)

    private fun boundedWorker(name: String, queueCapacity: Int): ExecutorService =
        ThreadPoolExecutor(1, 1, 0L, TimeUnit.MILLISECONDS, ArrayBlockingQueue(queueCapacity),
            { task -> Thread(task, name) })

    private fun runBackground(
        executor: ExecutorService, result: MethodChannel.Result, busyCode: String,
        work: () -> Unit,
    ) {
        try {
            executor.execute { work() }
        } catch (_: RejectedExecutionException) {
            result.error(busyCode, "Too many pending requests or activity is closing", null)
        }
    }

    private enum class PlaybackDocument(
        val channel: String,
        val errorPrefix: String,
        val formats: Set<String>,
        val maxBytes: Int,
        val invalidMessage: String,
    ) {
        SUBTITLE("app.jellyfincinema/subtitle_picker", "subtitle",
            setOf("srt", "ass", "ssa", "vtt", "webvtt"), Media3ExternalCaption.maxBytes,
            "Choose a text subtitle under 2 MB"),
        SHADER("app.jellyfincinema/shader_picker", "shader",
            setOf("glsl", "hook"), 1024 * 1024, "Choose a GLSL Shader up to 1 MB"),
    }

    private var documentPick: Pair<PlaybackDocument, MethodChannel.Result>? = null

    @Suppress("DEPRECATION")
    private fun pickPlaybackDocument(document: PlaybackDocument, result: MethodChannel.Result) {
        if (documentPick != null) {
            result.error("${document.errorPrefix}_picker_busy", "The file picker is already open", null)
            return
        }
        documentPick = document to result
        try {
            startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                // Providers often advertise subtitles and GLSL as octet-stream.
                type = "*/*"
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }, 7042)
        } catch (_: Exception) {
            documentPick = null
            result.error("${document.errorPrefix}_picker_unavailable", "Unable to open the file picker", null)
        }
    }

    @Deprecated("FlutterActivity forwards Android document results through this callback")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != 7042) return
        val (document, callback) = documentPick ?: return
        documentPick = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null || uri.scheme != "content") {
            callback.success(null)
            return
        }
        // The system grant covers that one document only. Never persist it
        // or pass a URI to either player, and cap bytes regardless of stat.
        runBackground(documentReads, callback, "${document.errorPrefix}_picker_busy") {
            val file = runCatching {
                val name = contentResolver.query(
                    uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null,
                )?.use { cursor ->
                    if (cursor.moveToFirst()) cursor.getString(0) else null
                } ?: error("No document filename")
                val format = name.substringAfterLast('.', "").lowercase()
                require(format in document.formats)
                val bytes = contentResolver.openInputStream(uri)?.use { input ->
                    val output = ByteArrayOutputStream()
                    val buffer = ByteArray(8192)
                    while (true) {
                        val size = input.read(buffer)
                        if (size == -1) break
                        require(output.size() + size <= document.maxBytes)
                        output.write(buffer, 0, size)
                    }
                    output.toByteArray()
                } ?: error("Unable to read document")
                require(bytes.isNotEmpty())
                mapOf("name" to name.take(120), "format" to format, "data" to bytes)
            }
            runOnUiThread {
                file.fold(
                    onSuccess = { callback.success(it) },
                    onFailure = { callback.error(
                        "${document.errorPrefix}_file_invalid", document.invalidMessage, null,
                    ) },
                )
            }
        }
    }

    override fun onPictureInPictureModeChanged(active: Boolean, configuration: Configuration) {
        super.onPictureInPictureModeChanged(active, configuration)
        if (active) videoLevels?.restoreBrightness()
        videoRefreshRate?.windowModeChanged()
        videoPip?.modeChanged(active)
    }

    override fun onMultiWindowModeChanged(active: Boolean, configuration: Configuration) {
        super.onMultiWindowModeChanged(active, configuration)
        videoRefreshRate?.windowModeChanged()
    }

    override fun onStart() {
        super.onStart()
        videoRefreshRate?.onStart()
        videoPip?.activityStarted()
    }

    override fun onStop() {
        videoLevels?.restoreBrightness()
        videoRefreshRate?.onStop()
        videoPip?.activityStopped()
        super.onStop()
    }

    override fun onDestroy() {
        documentReads.shutdown()
        videoProbes.shutdown()
        super.onDestroy()
    }

    private val regularDecoders by lazy {
        MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.filter { !it.isEncoder }
    }
    private val hardwareDecoders by lazy {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            // Older releases do not expose whether a codec is hardware accelerated.
            emptyList()
        } else {
            regularDecoders.filter { !it.isAlias && it.isHardwareAccelerated }
        }
    }

    private val capsByMime = mutableMapOf<Pair<String, Boolean>, List<MediaCodecInfo.CodecCapabilities>>()

    @Synchronized
    private fun capabilities(mime: String, software: Boolean): List<MediaCodecInfo.CodecCapabilities> =
        capsByMime.getOrPut(mime to software) {
            val systemNames = if (software) Media3SoftwareVideo.system(mime).map { it.name }.toSet()
                else emptySet()
            val decoders = if (software) regularDecoders.filter { it.name in systemNames }
                else hardwareDecoders
            decoders.mapNotNull { info ->
                runCatching { info.getCapabilitiesForType(mime) }
                    .getOrNull()?.takeUnless { caps ->
                        caps.isFeatureRequired(MediaCodecInfo.CodecCapabilities.FEATURE_SecurePlayback) ||
                            caps.isFeatureRequired(MediaCodecInfo.CodecCapabilities.FEATURE_TunneledPlayback)
                    }
            }
        }

    @Suppress("DEPRECATION")
    private fun displayHdrSnapshot(): Map<String, Any>? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) return null
        // Prefer the display the playback activity is actually attached to,
        // not an arbitrary external screen or the device's default display.
        val active: Display = window.decorView.display ?: return null
        val modeSpecific = Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE
        val capabilities = runCatching { active.hdrCapabilities }.getOrNull()
        val types = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            active.mode.supportedHdrTypes
        } else {
            capabilities?.supportedHdrTypes ?: return null
        }
        // Capability only. Android does not expose mpv's current HDR output
        // through this API. Luminance is display-wide, even when types are mode-specific.
        return buildMap {
            put("types", types.toList())
            put("modeSpecific", modeSpecific)
            if (capabilities != null && types.isNotEmpty()) {
                fun putLuminance(key: String, value: Float, allowZero: Boolean = false) {
                    if (value.isFinite() && (value > 0f || allowZero && value == 0f)) {
                        put(key, value.toDouble())
                    }
                }
                putLuminance("desiredMaxLuminance", capabilities.desiredMaxLuminance)
                putLuminance("desiredMaxAverageLuminance", capabilities.desiredMaxAverageLuminance)
                putLuminance("desiredMinLuminance", capabilities.desiredMinLuminance, allowZero = true)
            }
        }
    }

    private fun displayTimingSnapshot(): Map<String, Double>? {
        val active: Display = window.decorView.display ?: return null
        return buildMap {
            // The refresh rate reported to this application and the mode's
            // nominal refresh may differ. Neither measures presentation.
            val appRate = active.refreshRate.toDouble()
            if (appRate.isFinite() && appRate > 0) put("refreshHz", appRate)
            videoRefreshRate?.requestedHz?.let { put("requestedHz", it) }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                val modeRate = active.mode.refreshRate.toDouble()
                if (modeRate.isFinite() && modeRate > 0) put("modeHz", modeRate)
            }
        }
    }

    // Inventory only. The OpenSL ES playback object is owned by libmpv;
    // getDevices() doesn't identify the route used by that output.
    private fun audioOutputsSnapshot(): List<Map<String, Any>> {
        val audio = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        return audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS).map { device ->
            val type = when (device.type) {
                AudioDeviceInfo.TYPE_BUILTIN_SPEAKER, AudioDeviceInfo.TYPE_BUILTIN_SPEAKER_SAFE -> "speaker"
                AudioDeviceInfo.TYPE_BUILTIN_EARPIECE -> "earpiece"
                AudioDeviceInfo.TYPE_WIRED_HEADSET, AudioDeviceInfo.TYPE_WIRED_HEADPHONES -> "headphones"
                AudioDeviceInfo.TYPE_LINE_ANALOG, AudioDeviceInfo.TYPE_LINE_DIGITAL -> "line"
                AudioDeviceInfo.TYPE_BLUETOOTH_A2DP, AudioDeviceInfo.TYPE_BLUETOOTH_SCO,
                AudioDeviceInfo.TYPE_BLE_HEADSET, AudioDeviceInfo.TYPE_BLE_SPEAKER,
                AudioDeviceInfo.TYPE_BLE_BROADCAST, AudioDeviceInfo.TYPE_HEARING_AID -> "bluetooth"
                AudioDeviceInfo.TYPE_USB_DEVICE, AudioDeviceInfo.TYPE_USB_ACCESSORY,
                AudioDeviceInfo.TYPE_USB_HEADSET -> "usb"
                AudioDeviceInfo.TYPE_HDMI -> "hdmi"
                AudioDeviceInfo.TYPE_HDMI_ARC -> "arc"
                AudioDeviceInfo.TYPE_HDMI_EARC -> "earc"
                else -> "other"
            }
            val encodings = device.encodings.asSequence().mapNotNull { encoding ->
                when (encoding) {
                    AudioFormat.ENCODING_AC3 -> "ac3"
                    AudioFormat.ENCODING_E_AC3 -> "eac3"
                    AudioFormat.ENCODING_E_AC3_JOC -> "eac3-joc"
                    AudioFormat.ENCODING_AC4 -> "ac4"
                    AudioFormat.ENCODING_DOLBY_TRUEHD -> "truehd"
                    AudioFormat.ENCODING_DTS -> "dts"
                    AudioFormat.ENCODING_DTS_HD -> "dtshd"
                    else -> null
                }
            }.distinct().toList()
            mapOf("type" to type, "encodings" to encodings)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        videoAudioFocus = VideoAudioFocus(this, flutterEngine.dartExecutor.binaryMessenger)
        videoPip = VideoPictureInPicture(this, flutterEngine.dartExecutor.binaryMessenger)
        videoLevels = VideoGestureLevels(this, flutterEngine.dartExecutor.binaryMessenger)
        videoRefreshRate = VideoRefreshRate(this, flutterEngine.dartExecutor.binaryMessenger)
        MusicSystemBridge.bind(this, flutterEngine.dartExecutor.binaryMessenger)
        LanNetworkProbe.bind(this, flutterEngine.dartExecutor.binaryMessenger)
        PlaybackMetrics.bind(flutterEngine.dartExecutor.binaryMessenger)
        for (document in PlaybackDocument.entries) {
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, document.channel)
                .setMethodCallHandler { call, result ->
                    if (call.method == "pick") pickPlaybackDocument(document, result)
                    else result.notImplemented()
                }
        }
        flutterEngine.platformViewsController.registry.registerViewFactory(
            "app.jellyfincinema/dolby_surface",
            DolbyMediaSurfaceFactory(flutterEngine.dartExecutor.binaryMessenger)
        )
        flutterEngine.platformViewsController.registry.registerViewFactory(
            "app.jellyfincinema/hdr_native_surface",
            HdrTrialSurfaceFactory(flutterEngine.dartExecutor.binaryMessenger)
        )
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            VIDEO_CAPABILITIES_CHANNEL,
        ).setMethodCallHandler { call, result ->
            val method = call.method
            if (method == "media3SoftwareVideoInventory") {
                result.success(Media3SoftwareVideo.inventory())
                return@setMethodCallHandler
            }
            if (method == "media3AudioInventory") {
                result.success(Media3AudioInventory.inventory())
                return@setMethodCallHandler
            }
            if (method == "media3AudioTrackSupport") {
                result.success(Media3AudioInventory.support(
                    call.argument<String>("codec").orEmpty(),
                    call.argument<Int>("sampleRate") ?: 0,
                    call.argument<Int>("channels") ?: 0,
                ))
                return@setMethodCallHandler
            }
            if (method == "media3TrueHdDecoder") {
                result.success(runCatching {
                    FfmpegLibrary.supportsFormat(MimeTypes.AUDIO_TRUEHD)
                }.getOrDefault(false))
                return@setMethodCallHandler
            }
            if (method == "hdmiBitstreamEligible") {
                val codec = call.argument<String>("codec")
                val rate = call.argument<Int>("rate") ?: 0
                val count = call.argument<Int>("channels") ?: 0
                result.success(AndroidHdmiAudio(this).eligible(codec, rate, count))
                return@setMethodCallHandler
            }
            if (method == "audioOutputsSnapshot") {
                runCatching { audioOutputsSnapshot() }.fold(
                    onSuccess = { result.success(it) },
                    onFailure = { result.error("audio_outputs_failed", "Unable to query audio outputs", null) }
                )
                return@setMethodCallHandler
            }
            if (method == "videoMemorySnapshot") {
                runCatching {
                    val manager = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
                    val memory = ActivityManager.MemoryInfo()
                    manager.getMemoryInfo(memory)
                    mapOf(
                        "totalBytes" to memory.totalMem,
                        "availableBytes" to memory.availMem,
                        "thresholdBytes" to memory.threshold,
                        "lowRam" to manager.isLowRamDevice,
                        "processors" to Runtime.getRuntime().availableProcessors(),
                        "lowMemory" to memory.lowMemory
                    )
                }.fold(
                    onSuccess = { result.success(it) },
                    onFailure = { result.error("video_memory_failed", "Unable to query available memory", null) }
                )
                return@setMethodCallHandler
            }
            if (method == "displayTimingSnapshot") {
                runCatching { displayTimingSnapshot() }.fold(
                    onSuccess = { result.success(it) },
                    onFailure = { result.error("display_timing_failed", "Unable to query active display", null) }
                )
                return@setMethodCallHandler
            }
            if (method == "displayHdrSnapshot") {
                runCatching { displayHdrSnapshot() }.fold(
                    onSuccess = { result.success(it) },
                    onFailure = { result.error("display_hdr_failed", "Unable to query active display", null) }
                )
                return@setMethodCallHandler
            }
            if (method !in setOf("hevcProfiles", "supportsHevc", "extraVideoModes", "supportsExtraVideo", "supportsHdr10", "supportsHdrFormat")) {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val profile = call.argument<String>("profile")
            val codec = call.argument<String>("codec")
            val bitDepth = call.argument<Int>("bitDepth")
            val width = call.argument<Int>("width")
            val height = call.argument<Int>("height")
            val fps = call.argument<Double>("fps")
            val bitrate = call.argument<Number>("bitrate")?.toLong()
            val software = call.argument<Boolean>("software") == true
            runBackground(videoProbes, result, "video_probe_busy") {
                val answer = runCatching<Any> {
                    when (method) {
                        "hevcProfiles" -> listOf("main", "main 10").filter { mode ->
                            supportsVideo(mode, 1280, 720, 30.0, null)
                        }
                        "extraVideoModes" -> listOf("vp8", "vp9-8", "vp9-10", "vp9-hdr10", "vp9-hlg", "av1-8", "av1-10", "av1-hdr10", "av1-hdr10plus", "av1-hlg", "mpeg2video", "mpeg4").filter { mode ->
                            supportsVideo(mode, 1280, 720, 30.0, null)
                        }
                        "supportsHdr10" -> width != null && height != null && fps != null &&
                            supportsVideo("hevc-hdr10", width, height, fps, bitrate)
                        "supportsHdrFormat" -> {
                            val mode = when {
                                codec == "hevc" && profile == "sdr" && bitDepth == 8 -> "main"
                                codec == "hevc" && profile == "sdr" && bitDepth == 10 -> "main 10"
                                codec == "hevc" && profile in setOf("hdr10", "hdr10plus", "hlg", "dv4", "dv5", "dv7", "dv8") -> "hevc-$profile"
                                codec == "av1" && profile in setOf("hdr10", "hdr10plus", "hlg", "dv10") -> "av1-$profile"
                                codec == "vp9" && profile in setOf("hdr10", "hlg") -> "vp9-$profile"
                                else -> null
                            }
                            mode != null && width != null && height != null && fps != null &&
                                (supportsVideo(mode, width, height, fps, bitrate, software) ||
                                    (software && Media3SoftwareVideo.hasHdrSurfaceRenderer(mode)))
                        }
                        else -> profile != null && width != null && height != null && fps != null &&
                            supportsVideo(profile, width, height, fps, bitrate)
                    }
                }
                runOnUiThread {
                    answer.fold(
                        onSuccess = { result.success(it) },
                        onFailure = { result.error("video_probe_failed", "Unable to query video capabilities", null) }
                    )
                }
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        videoRefreshRate?.dispose()
        videoRefreshRate = null
        videoAudioFocus?.dispose()
        videoAudioFocus = null
        documentPick?.second?.success(null)
        documentPick = null
        for (document in PlaybackDocument.entries) {
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, document.channel)
                .setMethodCallHandler(null)
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, VIDEO_CAPABILITIES_CHANNEL)
            .setMethodCallHandler(null)
        videoLevels?.dispose()
        videoLevels = null
        videoPip?.dispose()
        videoPip = null
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger, "app.jellyfincinema/lan_http",
        ).setMethodCallHandler(null)
        MusicSystemBridge.unbind(flutterEngine.dartExecutor.binaryMessenger)
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private fun supportsVideo(
        profile: String, width: Int, height: Int, fps: Double, bitrate: Long?,
        software: Boolean = false,
    ): Boolean {
        val (mime, androidProfile) = when (profile) {
            "avc-baseline" -> MediaFormat.MIMETYPE_VIDEO_AVC to MediaCodecInfo.CodecProfileLevel.AVCProfileBaseline
            "avc-main" -> MediaFormat.MIMETYPE_VIDEO_AVC to MediaCodecInfo.CodecProfileLevel.AVCProfileMain
            "avc-high" -> MediaFormat.MIMETYPE_VIDEO_AVC to MediaCodecInfo.CodecProfileLevel.AVCProfileHigh
            "avc-high10" -> MediaFormat.MIMETYPE_VIDEO_AVC to MediaCodecInfo.CodecProfileLevel.AVCProfileHigh10
            "vc1" -> "video/wvc1" to null
            "main" -> MediaFormat.MIMETYPE_VIDEO_HEVC to MediaCodecInfo.CodecProfileLevel.HEVCProfileMain
            "main 10" -> MediaFormat.MIMETYPE_VIDEO_HEVC to MediaCodecInfo.CodecProfileLevel.HEVCProfileMain10
            "hevc-hdr10" -> MediaFormat.MIMETYPE_VIDEO_HEVC to MediaCodecInfo.CodecProfileLevel.HEVCProfileMain10HDR10
            "hevc-hdr10plus" -> MediaFormat.MIMETYPE_VIDEO_HEVC to MediaCodecInfo.CodecProfileLevel.HEVCProfileMain10HDR10Plus
            "hevc-dv4" -> MediaFormat.MIMETYPE_VIDEO_DOLBY_VISION to MediaCodecInfo.CodecProfileLevel.DolbyVisionProfileDvheDtr
            "hevc-dv5" -> MediaFormat.MIMETYPE_VIDEO_DOLBY_VISION to MediaCodecInfo.CodecProfileLevel.DolbyVisionProfileDvheStn
            "hevc-dv7" -> MediaFormat.MIMETYPE_VIDEO_DOLBY_VISION to MediaCodecInfo.CodecProfileLevel.DolbyVisionProfileDvheDtb
            "hevc-dv8" -> MediaFormat.MIMETYPE_VIDEO_DOLBY_VISION to MediaCodecInfo.CodecProfileLevel.DolbyVisionProfileDvheSt
            "hevc-hlg" -> MediaFormat.MIMETYPE_VIDEO_HEVC to MediaCodecInfo.CodecProfileLevel.HEVCProfileMain10
            "vp8" -> MediaFormat.MIMETYPE_VIDEO_VP8 to null
            "mpeg2video" -> MediaFormat.MIMETYPE_VIDEO_MPEG2 to null
            "mpeg4" -> MediaFormat.MIMETYPE_VIDEO_MPEG4 to null
            "vp9-8" -> MediaFormat.MIMETYPE_VIDEO_VP9 to MediaCodecInfo.CodecProfileLevel.VP9Profile0
            "vp9-10" -> MediaFormat.MIMETYPE_VIDEO_VP9 to MediaCodecInfo.CodecProfileLevel.VP9Profile2
            "vp9-hdr10", "vp9-hlg" -> MediaFormat.MIMETYPE_VIDEO_VP9 to MediaCodecInfo.CodecProfileLevel.VP9Profile2HDR
            "av1-dv10" -> MediaFormat.MIMETYPE_VIDEO_DOLBY_VISION to MediaCodecInfo.CodecProfileLevel.DolbyVisionProfileDvav110
            "av1-8" -> MediaFormat.MIMETYPE_VIDEO_AV1 to MediaCodecInfo.CodecProfileLevel.AV1ProfileMain8
            "av1-10", "av1-hlg" -> MediaFormat.MIMETYPE_VIDEO_AV1 to MediaCodecInfo.CodecProfileLevel.AV1ProfileMain10
            "av1-hdr10" -> MediaFormat.MIMETYPE_VIDEO_AV1 to MediaCodecInfo.CodecProfileLevel.AV1ProfileMain10HDR10
            "av1-hdr10plus" -> MediaFormat.MIMETYPE_VIDEO_AV1 to MediaCodecInfo.CodecProfileLevel.AV1ProfileMain10HDR10Plus
            else -> return false
        }
        return capabilities(mime, software).any { caps ->
            runCatching {
                val video = caps.videoCapabilities ?: return@runCatching false
                // Main10 carries the HDR10 base bitstream. Some vendors list
                // Main10 but not the Android HDR10 profile alias. Only try it
                // with the *same* PQ/BT.2020 and size/rate/bitrate query below.
                // HDR10+ and native Dolby continue to require exact profiles.
                val acceptedProfiles = when (profile) {
                    "avc-baseline" -> setOf(
                        androidProfile, MediaCodecInfo.CodecProfileLevel.AVCProfileConstrainedBaseline,
                    )
                    "avc-high" -> setOf(
                        androidProfile, MediaCodecInfo.CodecProfileLevel.AVCProfileConstrainedHigh,
                    )
                    "hevc-hdr10" -> setOf(
                        androidProfile, MediaCodecInfo.CodecProfileLevel.HEVCProfileMain10,
                    )
                    else -> setOf(androidProfile)
                }
                val exactProfile = if (androidProfile != null) {
                    caps.profileLevels.firstOrNull { it.profile == androidProfile }?.profile
                        ?: caps.profileLevels.firstOrNull { it.profile in acceptedProfiles }?.profile
                        ?: return@runCatching false
                } else null
                if (!video.areSizeAndRateSupported(width, height, fps) ||
                    (bitrate != null && bitrate > video.bitrateRange.upper.toLong())
                ) return@runCatching false
                // For HEVC, the format checks above and below determine
                // whether we can try playback. A missing throughput guarantee
                // is not a reason to force a transcode.
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q &&
                    profile in setOf("vp8", "vp9-8", "vp9-10", "av1-8", "av1-10")) {
                    val points = video.supportedPerformancePoints
                    val requested = MediaCodecInfo.VideoCapabilities.PerformancePoint(
                        width, height, kotlin.math.ceil(fps).toInt()
                    )
                    if (points != null && points.none { it.covers(requested) }) return@runCatching false
                }
                val format = MediaFormat.createVideoFormat(mime, width, height)
                if (exactProfile != null) format.setInteger(MediaFormat.KEY_PROFILE, exactProfile)
                format.setFloat(MediaFormat.KEY_FRAME_RATE, fps.toFloat())
                if (profile.endsWith("-hdr10") || profile.endsWith("-hdr10plus") || profile.endsWith("-hlg")) {
                    format.setInteger(MediaFormat.KEY_COLOR_TRANSFER,
                        if (profile.endsWith("-hlg")) MediaFormat.COLOR_TRANSFER_HLG else MediaFormat.COLOR_TRANSFER_ST2084)
                    format.setInteger(MediaFormat.KEY_COLOR_STANDARD, MediaFormat.COLOR_STANDARD_BT2020)
                }
                if (bitrate != null && bitrate in 1..Int.MAX_VALUE.toLong()) {
                    format.setInteger(MediaFormat.KEY_BIT_RATE, bitrate.toInt())
                }
                caps.isFormatSupported(format)
            }.getOrDefault(false)
        }
    }
}
