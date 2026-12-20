package app.jellyfincinema.jellyfin_cinema_mobile

import android.net.Uri
import androidx.media3.common.C
import androidx.media3.common.ParserException
import androidx.media3.extractor.DefaultExtractorsFactory
import androidx.media3.extractor.Extractor
import androidx.media3.extractor.ExtractorInput
import androidx.media3.extractor.ExtractorsFactory
import androidx.media3.extractor.ForwardingExtractor
import androidx.media3.extractor.ForwardingExtractorInput
import androidx.media3.extractor.PositionHolder
import androidx.media3.extractor.avi.AviExtractor

internal class AviRecordExtractorsFactory(
    private val upstream: DefaultExtractorsFactory = DefaultExtractorsFactory(),
) : ExtractorsFactory by upstream {
    override fun createExtractors(): Array<Extractor> = wrapAvi(upstream.createExtractors())

    override fun createExtractors(
        uri: Uri, responseHeaders: Map<String, List<String>>,
    ): Array<Extractor> = wrapAvi(upstream.createExtractors(uri, responseHeaders))

    private fun wrapAvi(extractors: Array<Extractor>): Array<Extractor> {
        for (index in extractors.indices) {
            val extractor = extractors[index]
            if (extractor is AviExtractor) extractors[index] = AviRecordExtractor(extractor)
        }
        return extractors
    }
}

internal class AviRecordExtractor(extractor: AviExtractor) : ForwardingExtractor(extractor) {
    private val header = ByteArray(12)
    private var recordInput: RecordInput? = null
    private var checkedRiffEnd = false
    private var trailingRiffPosition: Long? = null

    override fun read(input: ExtractorInput, seekPosition: PositionHolder): Int {
        val tail = trailingRiffPosition
        if (tail != null) {
            check(input.position == tail)
            if (peekHeader(input) && headerWord(header, 0) == AviExtractor.FOURCC_RIFF.toLong() &&
                headerWord(header, 8) == FOURCC_AVIX
            ) {
                throw ParserException.createForUnsupportedContainerFeature(
                    "Media3 AVI does not read subsequent OpenDML AVIX segments",
                )
            }
            trailingRiffPosition = null
            seekPosition.position = 0
            return Extractor.RESULT_SEEK
        }
        if (!checkedRiffEnd) {
            checkedRiffEnd = true
            if (input.position == 0L && input.length != C.LENGTH_UNSET.toLong() &&
                peekHeader(input) && headerWord(header, 0) == AviExtractor.FOURCC_RIFF.toLong() &&
                headerWord(header, 8) == AviExtractor.FOURCC_AVI_.toLong()
            ) {
                // OpenDML can append RIFF AVIX segments. Media3 stops at the
                // end of the first movi list, so reject a confirmed AVIX
                // continuation before returning a shortened playback.
                val riffEnd = 8L + headerWord(header, 4)
                val next = riffEnd + (riffEnd and 1L)
                if (next >= 12 && next <= input.length - header.size) {
                    trailingRiffPosition = next
                    seekPosition.position = next
                    return Extractor.RESULT_SEEK
                }
            }
        }
        val adjusted = recordInput?.takeIf { it.source === input }
            ?: RecordInput(input).also { recordInput = it }
        adjusted.recordPosition = C.INDEX_UNSET.toLong()
        return super.read(adjusted, seekPosition)
    }

    override fun release() {
        recordInput = null
        super.release()
    }

    private fun peekHeader(input: ExtractorInput): Boolean {
        try {
            return input.peekFully(header, 0, header.size, true)
        } finally {
            input.resetPeekPosition()
        }
    }

    private class RecordInput(val source: ExtractorInput) : ForwardingExtractorInput(source) {
        var recordPosition = C.INDEX_UNSET.toLong()

        override fun peekFully(target: ByteArray, offset: Int, length: Int) {
            val atReadPosition = peekPosition == position
            super.peekFully(target, offset, length)
            if (length == 12 && atReadPosition &&
                headerWord(target, offset) == AviExtractor.FOURCC_LIST.toLong() &&
                headerWord(target, offset + 8) == FOURCC_REC
            ) {
                val listSize = headerWord(target, offset + 4)
                if (listSize < 4 || (this.length != C.LENGTH_UNSET.toLong() &&
                        listSize > this.length - position - 8)) {
                    throw ParserException.createForMalformedContainer("Invalid AVI record list size", null)
                }
                recordPosition = position
            }
        }

        override fun skipFully(length: Int) {
            // Media3 1.11.1 and 1.12.0-rc01 peek a LIST header, then skip only
            // eight bytes for rec lists. Consume the four-byte list type too.
            // Media3 owns the samples and indexes, with original file offsets.
            val enterRecord = length == 8 && recordPosition == position
            recordPosition = C.INDEX_UNSET.toLong()
            super.skipFully(if (enterRecord) 12 else length)
        }
    }

    private companion object {
        const val FOURCC_AVIX = 0x58495641L
        const val FOURCC_REC = 0x20636572L

        fun headerWord(bytes: ByteArray, offset: Int): Long =
            (bytes[offset].toLong() and 0xff) or
                ((bytes[offset + 1].toLong() and 0xff) shl 8) or
                ((bytes[offset + 2].toLong() and 0xff) shl 16) or
                ((bytes[offset + 3].toLong() and 0xff) shl 24)
    }
}
