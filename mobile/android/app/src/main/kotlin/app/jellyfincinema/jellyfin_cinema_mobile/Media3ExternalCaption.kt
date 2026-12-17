package app.jellyfincinema.jellyfin_cinema_mobile

import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MimeTypes
import androidx.media3.common.text.Cue
import androidx.media3.common.util.UnstableApi
import androidx.media3.extractor.text.CuesWithTiming
import androidx.media3.extractor.text.DefaultSubtitleParserFactory
import androidx.media3.extractor.text.SubtitleParser

/** Local, seekable text cues. Uses Media3's real SRT, WebVTT and SSA parsers;
 * offsets are always relative to the original video's timebase. */
@OptIn(UnstableApi::class)
internal class Media3ExternalCaption private constructor(
    private val events: List<CuesWithTiming>,
    private val merge: Boolean,
) {
    private val maxEnd = LongArray(events.size)
    init {
        var largest = Long.MIN_VALUE
        events.forEachIndexed { index, event ->
            val end = if (event.endTimeUs == C.TIME_UNSET) Long.MAX_VALUE else event.endTimeUs
            largest = maxOf(largest, end)
            maxEnd[index] = largest
        }
    }

    fun at(positionMs: Long): List<Cue> {
        val time = positionMs.coerceAtLeast(0L) * 1000
        var low = 0
        var high = events.size
        while (low < high) {
            val mid = (low + high) ushr 1
            if (events[mid].startTimeUs <= time) low = mid + 1 else high = mid
        }
        if (low == 0) return emptyList()
        if (!merge) {
            val event = events[low - 1]
            return if (event.endTimeUs == C.TIME_UNSET || time < event.endTimeUs)
                event.cues else emptyList()
        }
        val active = ArrayList<CuesWithTiming>()
        var index = low - 1
        while (index >= 0 && maxEnd[index] > time) {
            val event = events[index--]
            if (event.endTimeUs == C.TIME_UNSET || time < event.endTimeUs) active.add(event)
        }
        return active.asReversed().flatMap { it.cues }
    }

    companion object {
        const val maxBytes = 2 * 1024 * 1024

        fun parse(bytes: ByteArray, extension: String): Media3ExternalCaption {
            require(bytes.isNotEmpty() && bytes.size <= maxBytes)
            val mime = when (extension.lowercase()) {
                "srt" -> MimeTypes.APPLICATION_SUBRIP
                "ass", "ssa" -> MimeTypes.TEXT_SSA
                "vtt", "webvtt" -> MimeTypes.TEXT_VTT
                else -> error("Unsupported text subtitle")
            }
            val format = Format.Builder().setSampleMimeType(mime).build()
            val parser = DefaultSubtitleParserFactory().create(format)
            val events = ArrayList<CuesWithTiming>()
            parser.parse(bytes, SubtitleParser.OutputOptions.allCues()) { event ->
                require(events.size < 50_000)
                if (event.startTimeUs != C.TIME_UNSET) events.add(event)
            }
            require(events.any { it.cues.isNotEmpty() })
            return Media3ExternalCaption(
                events.sortedBy { it.startTimeUs },
                parser.cueReplacementBehavior == Format.CUE_REPLACEMENT_BEHAVIOR_MERGE,
            )
        }
    }
}
