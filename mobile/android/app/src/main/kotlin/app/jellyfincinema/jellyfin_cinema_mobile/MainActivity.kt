package app.jellyfincinema.jellyfin_cinema_mobile

import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.media.MediaFormat
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val hevcDecoders by lazy {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            // Older releases do not expose whether a codec is hardware accelerated.
            emptyList()
        } else {
            MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos
                .filter { !it.isEncoder && !it.isAlias && it.isHardwareAccelerated }
                .mapNotNull { info ->
                    runCatching { info.getCapabilitiesForType(MediaFormat.MIMETYPE_VIDEO_HEVC) }
                        .getOrNull()?.takeUnless { caps ->
                            caps.isFeatureRequired(MediaCodecInfo.CodecCapabilities.FEATURE_SecurePlayback) ||
                                caps.isFeatureRequired(MediaCodecInfo.CodecCapabilities.FEATURE_TunneledPlayback)
                        }
                }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "app.jellyfincinema/android_video_capabilities"
        ).setMethodCallHandler { call, result ->
            val method = call.method
            if (method != "hevcProfiles" && method != "supportsHevc") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val profile = call.argument<String>("profile")
            val width = call.argument<Int>("width")
            val height = call.argument<Int>("height")
            val fps = call.argument<Double>("fps")
            val bitrate = call.argument<Number>("bitrate")?.toLong()
            Thread {
                val answer = runCatching<Any> {
                    if (method == "hevcProfiles") {
                        listOf("main", "main 10").filter { name ->
                            supportsHevc(name, 1280, 720, 30.0, null)
                        }
                    } else {
                        profile != null && width != null && height != null && fps != null &&
                            supportsHevc(profile, width, height, fps, bitrate)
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

    private fun supportsHevc(
        profile: String, width: Int, height: Int, fps: Double, bitrate: Long?
    ): Boolean {
        val androidProfile = when (profile) {
            "main" -> MediaCodecInfo.CodecProfileLevel.HEVCProfileMain
            "main 10" -> MediaCodecInfo.CodecProfileLevel.HEVCProfileMain10
            else -> return false
        }
        return hevcDecoders.any { caps ->
            runCatching {
                val video = caps.videoCapabilities ?: return@runCatching false
                if (caps.profileLevels.none { it.profile == androidProfile } ||
                    !video.areSizeAndRateSupported(width, height, fps) ||
                    (bitrate != null && bitrate > video.bitrateRange.upper.toLong())
                ) return@runCatching false
                val format = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_HEVC, width, height)
                format.setInteger(MediaFormat.KEY_PROFILE, androidProfile)
                format.setFloat(MediaFormat.KEY_FRAME_RATE, fps.toFloat())
                if (bitrate != null && bitrate in 1..Int.MAX_VALUE.toLong()) {
                    format.setInteger(MediaFormat.KEY_BIT_RATE, bitrate.toInt())
                }
                caps.isFormatSupported(format)
            }.getOrDefault(false)
        }
    }
}
