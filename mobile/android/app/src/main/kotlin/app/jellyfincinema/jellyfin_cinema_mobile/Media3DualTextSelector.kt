package app.jellyfincinema.jellyfin_cinema_mobile

import android.content.Context
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MimeTypes
import androidx.media3.common.Timeline
import androidx.media3.common.TrackSelectionParameters
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.RendererCapabilities
import androidx.media3.exoplayer.RendererConfiguration
import androidx.media3.exoplayer.source.MediaSource.MediaPeriodId
import androidx.media3.exoplayer.source.TrackGroupArray
import androidx.media3.exoplayer.trackselection.DefaultTrackSelector
import androidx.media3.exoplayer.trackselection.FixedTrackSelection
import androidx.media3.exoplayer.trackselection.TrackSelector
import androidx.media3.exoplayer.trackselection.TrackSelectorResult
import androidx.media3.exoplayer.upstream.BandwidthMeter

@OptIn(UnstableApi::class)
internal fun media3TextMime(format: Format): String? =
    if (format.sampleMimeType == MimeTypes.APPLICATION_MEDIA3_CUES) format.codecs
    else format.sampleMimeType

@OptIn(UnstableApi::class)
internal fun isSecondaryText(format: Format): Boolean =
    media3TextMime(format) in setOf(
        MimeTypes.TEXT_SSA, MimeTypes.TEXT_VTT, MimeTypes.APPLICATION_MP4VTT,
        MimeTypes.APPLICATION_SUBRIP, MimeTypes.APPLICATION_TX3G, MimeTypes.APPLICATION_TTML,
    )

/** Keep Media3's normal video/audio/primary selection unchanged. Insert one
 * distinct text SampleStream into the second TextRenderer from the same
 * ProgressiveMediaPeriod. No second decoder/player or second video request. */
@OptIn(UnstableApi::class)
internal class Media3DualTextSelector(context: Context) : TrackSelector() {
    private val normal = DefaultTrackSelector(context)
    @Volatile private var secondaryId: String? = null
    var activePrimaryId: String? = null
        private set
    var activeSecondaryId: String? = null
        private set

    private data class Selection(val info: Any?, val primary: String?, val secondary: String?)

    fun refreshAudioOutput() = invalidate(null)

    fun useSecondary(groupId: String?) {
        if (secondaryId == groupId) return
        secondaryId = groupId
        invalidate(null)
    }

    override fun init(listener: InvalidationListener, bandwidthMeter: BandwidthMeter) {
        super.init(listener, bandwidthMeter)
        normal.init(listener, bandwidthMeter)
    }

    override fun release() {
        normal.release()
        super.release()
    }

    override fun getParameters(): TrackSelectionParameters = normal.parameters
    override fun setParameters(parameters: TrackSelectionParameters) = normal.setParameters(parameters)
    override fun isSetParametersSupported(): Boolean = true
    override fun setAudioAttributes(audioAttributes: AudioAttributes) = normal.setAudioAttributes(audioAttributes)
    override fun getRendererCapabilitiesListener(): RendererCapabilities.Listener? =
        normal.rendererCapabilitiesListener

    override fun onParametersActivated(parameters: TrackSelectionParameters?) =
        normal.onParametersActivated(parameters)

    override fun onSelectionActivated(info: Any?) {
        val selection = info as? Selection
        activePrimaryId = selection?.primary
        activeSecondaryId = selection?.secondary
        normal.onSelectionActivated(selection?.info)
    }

    override fun selectTracks(
        rendererCapabilities: Array<RendererCapabilities>,
        trackGroups: TrackGroupArray,
        periodId: MediaPeriodId,
        timeline: Timeline,
    ): TrackSelectorResult {
        val result = normal.selectTracks(rendererCapabilities, trackGroups, periodId, timeline)
        // The extra TextRenderer follows the normal one. Media3 maps text
        // groups to the first suitable renderer, so it remains empty by default.
        val textSlots = rendererCapabilities.indices.filter {
            rendererCapabilities[it].trackType == C.TRACK_TYPE_TEXT
        }
        val primary = textSlots.firstOrNull()?.let { result.selections[it]?.trackGroup?.id }
        val extra = textSlots.getOrNull(1)
        val requested = secondaryId
        val group = if (requested == null || requested == primary) null else
            (0 until trackGroups.length).asSequence().map(trackGroups::get).firstOrNull {
                it.id == requested && it.type == C.TRACK_TYPE_TEXT &&
                    it.length == 1 && isSecondaryText(it.getFormat(0))
            }
        if (extra == null || group == null ||
            !RendererCapabilities.isFormatSupported(
                rendererCapabilities[extra].supportsFormat(group.getFormat(0)), false,
            )) {
            return TrackSelectorResult(
                result.rendererConfigurations, result.selections, result.tracks,
                Selection(result.info, primary, null),
            )
        }
        val configs = result.rendererConfigurations.copyOf()
        val selections = result.selections.copyOf()
        configs[extra] = RendererConfiguration.DEFAULT
        selections[extra] = FixedTrackSelection(group, 0)
        // The public track list reports only the primary as 'selected', so
        // the existing control and next-episode matching don't confuse lanes.
        return TrackSelectorResult(
            configs, selections, result.tracks, Selection(result.info, primary, group.id),
        )
    }
}
