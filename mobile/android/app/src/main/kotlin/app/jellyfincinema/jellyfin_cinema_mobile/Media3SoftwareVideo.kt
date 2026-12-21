package app.jellyfincinema.jellyfin_cinema_mobile

import android.hardware.DataSpace
import android.media.MediaFormat
import android.os.Build
import android.view.Surface
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector

/** Positive identities only: unknown or accelerated codecs cannot pass manual soft mode. */
@OptIn(UnstableApi::class)
internal object Media3SoftwareVideo {
    private val surfaceBridgeAvailable by lazy {
        runCatching { System.loadLibrary("cinema_mpv_pq") }.isSuccess
    }
    private val mimes = mapOf(
        "h264" to MimeTypes.VIDEO_H264, "hevc" to MimeTypes.VIDEO_H265,
        "vp8" to MimeTypes.VIDEO_VP8, "vp9" to MimeTypes.VIDEO_VP9,
        "av1" to MimeTypes.VIDEO_AV1, "mpeg2video" to MimeTypes.VIDEO_MPEG2,
        "mpeg4" to MimeTypes.VIDEO_MP4V, "vc1" to MimeTypes.VIDEO_VC1,
    )

    private fun extensionAvailable(mime: String): Boolean {
        val clazz = when (mime) {
            MimeTypes.VIDEO_AV1 -> "androidx.media3.decoder.av1.Dav1dLibrary"
            MimeTypes.VIDEO_VP9 -> "androidx.media3.decoder.vp9.VpxLibrary"
            else -> return false
        }
        return runCatching {
            Class.forName(clazz).getMethod("isAvailable").invoke(null) == true
        }.getOrDefault(false)
    }

    fun system(mime: String) = runCatching {
        MediaCodecSelector.DEFAULT.getDecoderInfos(mime, false, false)
            .filter { it.softwareOnly && !it.hardwareAccelerated }
    }.getOrDefault(emptyList())

    fun inventory(): List<String> = mimes.filterValues { mime ->
        system(mime).isNotEmpty() || extensionAvailable(mime)
    }.keys.toList()

    fun confirmed(mime: String?, name: String): Boolean {
        if (mime == null) return false
        if (system(mime).any { it.name == name }) return true
        return when (mime) {
            MimeTypes.VIDEO_AV1 -> name == "libdav1d" && extensionAvailable(mime)
            MimeTypes.VIDEO_VP9 -> name.startsWith("libvpx") && extensionAvailable(mime)
            else -> false
        }
    }

    // The dav1d renderer submits PQ/HLG P010 to a Surface. Verify the actual
    // window after the first frame. Dynamic HDR metadata has its own path.
    fun hasHdrSurfaceRenderer(mode: String): Boolean =
        (mode == "av1-hdr10" || mode == "av1-hlg") &&
            extensionAvailable(MimeTypes.VIDEO_AV1) && hasSurfaceBridge()

    fun hdrSurfaceTransfer(surface: Surface): Int? {
        if (!surface.isValid || !hasSurfaceBridge()) return null
        return when (readHdrSurfaceDataSpace(surface)) {
            DataSpace.DATASPACE_BT2020_PQ -> MediaFormat.COLOR_TRANSFER_ST2084
            DataSpace.DATASPACE_BT2020_HLG -> MediaFormat.COLOR_TRANSFER_HLG
            else -> null
        }
    }

    private fun hasSurfaceBridge(): Boolean = Build.VERSION.SDK_INT >= 28 && surfaceBridgeAvailable

    private external fun readHdrSurfaceDataSpace(surface: Surface): Int
}
