package app.jellyfincinema.jellyfin_cinema_mobile

import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.decoder.ffmpeg.FfmpegLibrary
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector

/** The audio candidates used by Media3, never the libmpv decoder list. */
@OptIn(UnstableApi::class)
internal object Media3AudioInventory {
    private val codecs = mapOf(
        "aac" to listOf("audio/mp4a-latm"),
        "ac3" to listOf("audio/ac3"),
        "eac3" to listOf("audio/eac3", "audio/eac3-joc"),
        "truehd" to listOf("audio/true-hd"),
        "dts" to listOf("audio/vnd.dts", "audio/vnd.dts.hd"),
        "flac" to listOf("audio/flac"),
        "opus" to listOf("audio/opus"),
        "vorbis" to listOf("audio/vorbis"),
        "mp3" to listOf("audio/mpeg"),
        "alac" to listOf("audio/alac"),
        "pcm_s16le" to listOf("audio/raw"),
        "pcm_s24le" to listOf("audio/raw"),
        "pcm_s32le" to listOf("audio/raw"),
    )

    fun inventory(): List<String> = codecs.keys.filter {
        support(it, 0, 0) != null
    }

    fun support(codec: String, rate: Int, channels: Int): String? {
        val mimeTypes = codecs[codec] ?: return null
        for (mime in mimeTypes) {
            // Raw PCM is already decoded; renderer/AudioTrack verify output.
            if (mime == "audio/raw") return "pcm"
            val system = runCatching {
                MediaCodecSelector.DEFAULT.getDecoderInfos(mime, false, false)
                    .any { decoder ->
                        val audio = decoder.capabilities?.audioCapabilities
                        audio != null &&
                            (rate <= 0 || audio.isSampleRateSupported(rate)) &&
                            (channels <= 0 || audio.maxInputChannelCount >= channels)
                    }
            }.getOrDefault(false)
            if (system) return "system"
        }
        return if (mimeTypes.any { runCatching { FfmpegLibrary.supportsFormat(it) }
                .getOrDefault(false) }) "ffmpeg" else null
    }
}
