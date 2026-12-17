package app.jellyfincinema.jellyfin_cinema_mobile

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioTrack
import android.os.Build
import android.os.SystemClock
import androidx.annotation.OptIn
import androidx.media3.common.Format
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.audio.AudioOffloadSupport
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.ForwardingAudioSink
import java.nio.ByteBuffer

/** The selected media route is not the list of connected devices. Only a
 * single currently selected HDMI/ARC/eARC route with direct bitstream support
 * for the codec, sample rate and channel mask is eligible. */
internal class AndroidHdmiAudio(context: Context) {
    private val manager = context.getSystemService(AudioManager::class.java)
    private val attributes = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_MEDIA)
        .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE).build()

    fun eligible(codec: String?, sampleRate: Int, channels: Int): Boolean {
        if (Build.VERSION.SDK_INT < 33 || manager == null) return false
        if (sampleRate !in 8000..192000) return false
        val encoding = when (codec) {
            "ac3", "ac-3" -> AudioFormat.ENCODING_AC3
            "eac3", "e-ac-3" -> AudioFormat.ENCODING_E_AC3
            "eac3-joc" -> AudioFormat.ENCODING_E_AC3_JOC
            "truehd", "true-hd" -> AudioFormat.ENCODING_DOLBY_TRUEHD
            "dts" -> AudioFormat.ENCODING_DTS
            "dts-hd", "dtshd", "vnd.dts.hd" -> AudioFormat.ENCODING_DTS_HD
            else -> return false
        }
        val mask = when (channels) {
            1 -> AudioFormat.CHANNEL_OUT_MONO
            2 -> AudioFormat.CHANNEL_OUT_STEREO
            6 -> AudioFormat.CHANNEL_OUT_5POINT1
            8 -> AudioFormat.CHANNEL_OUT_7POINT1_SURROUND
            else -> return false
        }
        return runCatching {
            val route = manager.getAudioDevicesForAttributes(attributes).singleOrNull()
                ?: return false
            if (route.type !in setOf(
                    AudioDeviceInfo.TYPE_HDMI, AudioDeviceInfo.TYPE_HDMI_ARC,
                    AudioDeviceInfo.TYPE_HDMI_EARC,
                ) || encoding !in route.encodings) return false
            val format = AudioFormat.Builder().setEncoding(encoding)
                .setSampleRate(sampleRate).setChannelMask(mask).build()
            (AudioManager.getDirectPlaybackSupport(format, attributes) and
                AudioManager.DIRECT_PLAYBACK_BITSTREAM_SUPPORTED) != 0
        }.getOrDefault(false)
    }
}

/** MediaCodec/FFmpeg may still decode compressed tracks to PCM. This only
 * filters encoded output for the sink, never the formats the player can read. */
@OptIn(UnstableApi::class)
internal class MobileRouteAudioSink(
    delegate: AudioSink,
    private val route: AndroidHdmiAudio,
    private val preferHdmi: () -> Boolean,
) : ForwardingAudioSink(delegate) {
    private var input: Format? = null
    private var checkedAt = Long.MIN_VALUE
    private var lastEligible = false
    @Volatile var writtenMode: String? = null
        private set
    @Volatile var attemptedEncoded = false
        private set

    private fun encodedAllowed(format: Format): Boolean {
        if (!preferHdmi()) return false
        val codec = when (format.sampleMimeType) {
            MimeTypes.AUDIO_AC3 -> "ac3"
            MimeTypes.AUDIO_E_AC3 -> "eac3"
            MimeTypes.AUDIO_E_AC3_JOC -> "eac3-joc"
            MimeTypes.AUDIO_TRUEHD -> "truehd"
            MimeTypes.AUDIO_DTS -> "dts"
            MimeTypes.AUDIO_DTS_HD -> "dts-hd"
            else -> return false
        }
        return route.eligible(codec, format.sampleRate, format.channelCount)
    }

    override fun supportsFormat(format: Format): Boolean =
        getFormatSupport(format) != AudioSink.SINK_FORMAT_UNSUPPORTED

    override fun getFormatSupport(format: Format): Int =
        if (format.sampleMimeType == MimeTypes.AUDIO_RAW || encodedAllowed(format)) {
            super.getFormatSupport(format)
        } else {
            AudioSink.SINK_FORMAT_UNSUPPORTED
        }

    override fun getFormatOffloadSupport(format: Format): AudioOffloadSupport =
        AudioOffloadSupport.DEFAULT_UNSUPPORTED

    override fun configure(audioSinkConfig: AudioSink.AudioSinkConfig) {
        val format = audioSinkConfig.format
        attemptedEncoded = format.sampleMimeType != MimeTypes.AUDIO_RAW
        writtenMode = null
        input = format
        checkedAt = Long.MIN_VALUE
        if (attemptedEncoded && !encodedAllowed(format)) {
            throw AudioSink.ConfigurationException("HDMI bitstream route no longer verified", format)
        }
        super.configure(audioSinkConfig)
    }

    override fun handleBuffer(
        buffer: ByteBuffer, presentationTimeUs: Long, encodedAccessUnitCount: Int,
    ): Boolean {
        val format = input
        val encoded = format != null && format.sampleMimeType != MimeTypes.AUDIO_RAW
        if (encoded && format != null) {
            val now = SystemClock.elapsedRealtime()
            if (checkedAt == Long.MIN_VALUE || now - checkedAt >= 500) {
                checkedAt = now
                lastEligible = encodedAllowed(format)
            }
            if (!lastEligible || !preferHdmi()) {
                writtenMode = null
                throw AudioSink.WriteException(AudioTrack.ERROR_DEAD_OBJECT, format, false)
            }
        }
        val before = buffer.remaining()
        val accepted = super.handleBuffer(buffer, presentationTimeUs, encodedAccessUnitCount)
        if (format != null && before > buffer.remaining()) {
            writtenMode = if (encoded) "bitstream" else "pcm"
        }
        return accepted
    }

    override fun flush() {
        writtenMode = null
        checkedAt = Long.MIN_VALUE
        super.flush()
    }

    override fun reset() {
        writtenMode = null
        attemptedEncoded = false
        input = null
        checkedAt = Long.MIN_VALUE
        super.reset()
    }
}
