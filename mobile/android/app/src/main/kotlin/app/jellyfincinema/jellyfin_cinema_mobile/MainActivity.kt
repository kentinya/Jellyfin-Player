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
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.provider.OpenableColumns
import android.view.Display
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.net.InetAddress
import java.net.Inet4Address

class MainActivity : FlutterActivity() {
    private var videoPip: VideoPictureInPicture? = null
    private var videoLevels: VideoGestureLevels? = null

    private var subtitlePick: MethodChannel.Result? = null

    @Suppress("DEPRECATION")
    private fun pickSubtitle(result: MethodChannel.Result) {
        if (subtitlePick != null) {
            result.error("subtitle_picker_busy", "The subtitle picker is already open", null)
            return
        }
        subtitlePick = result
        try {
            startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                // Providers often advertise .ass / .srt as octet-stream.
                type = "*/*"
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }, 7042)
        } catch (_: Exception) {
            subtitlePick = null
            result.error("subtitle_picker_unavailable", "Unable to open the file picker", null)
        }
    }

    @Deprecated("FlutterActivity forwards Android document results through this callback")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != 7042) return
        val callback = subtitlePick ?: return
        subtitlePick = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null || uri.scheme != "content") {
            callback.success(null)
            return
        }
        // The system grant covers that one document only. Never persist it
        // or pass a URI to either player, and cap bytes regardless of stat.
        Thread {
            val file = runCatching {
                val name = contentResolver.query(
                    uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null,
                )?.use { cursor ->
                    if (cursor.moveToFirst()) cursor.getString(0) else null
                } ?: error("No subtitle filename")
                val format = name.substringAfterLast('.', "").lowercase()
                require(format in setOf("srt", "ass", "ssa", "vtt", "webvtt"))
                val bytes = contentResolver.openInputStream(uri)?.use { input ->
                    val output = ByteArrayOutputStream()
                    val buffer = ByteArray(8192)
                    while (true) {
                        val size = input.read(buffer)
                        if (size == -1) break
                        require(output.size() + size <= Media3ExternalCaption.maxBytes)
                        output.write(buffer, 0, size)
                    }
                    output.toByteArray()
                } ?: error("Unable to read subtitle")
                require(bytes.isNotEmpty())
                mapOf("name" to name.take(120), "format" to format, "data" to bytes)
            }
            runOnUiThread {
                file.fold(
                    onSuccess = { callback.success(it) },
                    onFailure = { callback.error(
                        "subtitle_file_invalid", "Choose a text subtitle under 2 MB", null,
                    ) },
                )
            }
        }.start()
    }

    override fun onPictureInPictureModeChanged(active: Boolean, configuration: Configuration) {
        super.onPictureInPictureModeChanged(active, configuration)
        if (active) videoLevels?.restoreBrightness()
        videoPip?.modeChanged(active)
    }

    override fun onStart() {
        super.onStart()
        videoPip?.activityStarted()
    }

    override fun onStop() {
        videoLevels?.restoreBrightness()
        videoPip?.activityStopped()
        super.onStop()
    }

    private val hardwareDecoders by lazy {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            // Older releases do not expose whether a codec is hardware accelerated.
            emptyList()
        } else {
            MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos
                .filter { !it.isEncoder && !it.isAlias && it.isHardwareAccelerated }
        }
    }

    private val capsByMime = mutableMapOf<String, List<MediaCodecInfo.CodecCapabilities>>()

    @Synchronized
    private fun capabilities(mime: String): List<MediaCodecInfo.CodecCapabilities> =
        capsByMime.getOrPut(mime) {
            hardwareDecoders.mapNotNull { info ->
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
        val types = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            active.mode.supportedHdrTypes
        } else {
            active.hdrCapabilities?.supportedHdrTypes ?: return null
        }
        // Capability only. Android does not expose mpv's current HDR output
        // through this API and we do not change the Window color mode.
        return mapOf("types" to types.toList(), "modeSpecific" to modeSpecific)
    }

    private fun displayTimingSnapshot(): Map<String, Double>? {
        val active: Display = window.decorView.display ?: return null
        return buildMap {
            // The refresh rate reported to this application and the mode's
            // nominal refresh may differ. Neither measures presentation.
            val appRate = active.refreshRate.toDouble()
            if (appRate.isFinite() && appRate > 0) put("refreshHz", appRate)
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

    private fun lanNetwork(host: String?): String? {
        val parts = host?.split('.') ?: return null
        if (parts.size != 4) return null
        val octets = parts.map { part ->
            val n = part.toIntOrNull() ?: return null
            if (n !in 0..255 || n.toString() != part) return null
            n
        }
        if (!(octets[0] == 10 ||
                (octets[0] == 172 && octets[1] in 16..31) ||
                (octets[0] == 192 && octets[1] == 168))) return null
        val manager = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val active = manager.activeNetwork ?: return null
        val caps = manager.getNetworkCapabilities(active) ?: return null
        if (caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN) ||
            !(caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
                caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET))) return null
        val link = manager.getLinkProperties(active) ?: return null
        val address = InetAddress.getByAddress(octets.map { it.toByte() }.toByteArray())
        // Require an explicit private-network route, not a generic default
        // route towards a mobile carrier or arbitrary upstream router.
        if (link.routes.none { it.destination.prefixLength > 0 && it.matches(address) }) {
            return null
        }
        val candidates = link.linkAddresses.filter { it.address is Inet4Address }
        val source = candidates.firstOrNull { candidate ->
            val mask = if (candidate.prefixLength == 0) 0 else
                -1 shl (32 - candidate.prefixLength)
            fun intValue(bytes: ByteArray): Int =
                bytes.fold(0) { acc, byte -> (acc shl 8) or (byte.toInt() and 0xff) }
            (intValue(candidate.address.address) and mask) == (intValue(address.address) and mask)
        } ?: candidates.firstOrNull() ?: return null
        return "${active.networkHandle}|${source.address.hostAddress}"
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        videoPip = VideoPictureInPicture(this, flutterEngine.dartExecutor.binaryMessenger)
        videoLevels = VideoGestureLevels(this, flutterEngine.dartExecutor.binaryMessenger)
        MusicSystemBridge.bind(this, flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger, "app.jellyfincinema/lan_http",
        ).setMethodCallHandler { call, result ->
            if (call.method != "network") result.notImplemented()
            else result.success(runCatching { lanNetwork(call.argument<String>("host")) }.getOrNull())
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger, "app.jellyfincinema/subtitle_picker",
        ).setMethodCallHandler { call, result ->
            if (call.method == "pick") pickSubtitle(result) else result.notImplemented()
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
            "app.jellyfincinema/android_video_capabilities"
        ).setMethodCallHandler { call, result ->
            val method = call.method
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
            Thread {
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
                                codec == "hevc" && profile in setOf("hdr10", "hdr10plus", "hlg", "dv5", "dv7", "dv8") -> "hevc-$profile"
                                codec == "av1" && profile in setOf("hdr10", "hdr10plus", "hlg") -> "av1-$profile"
                                codec == "vp9" && profile in setOf("hdr10", "hlg") -> "vp9-$profile"
                                else -> null
                            }
                            mode != null && width != null && height != null && fps != null &&
                                supportsVideo(mode, width, height, fps, bitrate)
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
            }.start()
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        subtitlePick?.success(null)
        subtitlePick = null
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger, "app.jellyfincinema/subtitle_picker",
        ).setMethodCallHandler(null)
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
        profile: String, width: Int, height: Int, fps: Double, bitrate: Long?
    ): Boolean {
        val (mime, androidProfile) = when (profile) {
            "main" -> MediaFormat.MIMETYPE_VIDEO_HEVC to MediaCodecInfo.CodecProfileLevel.HEVCProfileMain
            "main 10" -> MediaFormat.MIMETYPE_VIDEO_HEVC to MediaCodecInfo.CodecProfileLevel.HEVCProfileMain10
            "hevc-hdr10" -> MediaFormat.MIMETYPE_VIDEO_HEVC to MediaCodecInfo.CodecProfileLevel.HEVCProfileMain10HDR10
            "hevc-hdr10plus" -> MediaFormat.MIMETYPE_VIDEO_HEVC to MediaCodecInfo.CodecProfileLevel.HEVCProfileMain10HDR10Plus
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
            "av1-8" -> MediaFormat.MIMETYPE_VIDEO_AV1 to MediaCodecInfo.CodecProfileLevel.AV1ProfileMain8
            "av1-10", "av1-hlg" -> MediaFormat.MIMETYPE_VIDEO_AV1 to MediaCodecInfo.CodecProfileLevel.AV1ProfileMain10
            "av1-hdr10" -> MediaFormat.MIMETYPE_VIDEO_AV1 to MediaCodecInfo.CodecProfileLevel.AV1ProfileMain10HDR10
            "av1-hdr10plus" -> MediaFormat.MIMETYPE_VIDEO_AV1 to MediaCodecInfo.CodecProfileLevel.AV1ProfileMain10HDR10Plus
            else -> return false
        }
        return capabilities(mime).any { caps ->
            runCatching {
                val video = caps.videoCapabilities ?: return@runCatching false
                if ((androidProfile != null && caps.profileLevels.none { it.profile == androidProfile }) ||
                    !video.areSizeAndRateSupported(width, height, fps) ||
                    (bitrate != null && bitrate > video.bitrateRange.upper.toLong())
                ) return@runCatching false
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q &&
                    profile in setOf("main", "main 10", "vp8", "vp9-8", "vp9-10", "av1-8", "av1-10")) {
                    val points = video.supportedPerformancePoints
                    // Null means the vendor did not report these data; do
                    // not treat that as a negative capability on older HALs.
                    val requested = MediaCodecInfo.VideoCapabilities.PerformancePoint(
                        width, height, kotlin.math.ceil(fps).toInt()
                    )
                    if (points != null && points.none { it.covers(requested) }) return@runCatching false
                }
                val format = MediaFormat.createVideoFormat(mime, width, height)
                if (androidProfile != null) format.setInteger(MediaFormat.KEY_PROFILE, androidProfile)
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
