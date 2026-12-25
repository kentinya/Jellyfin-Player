package app.jellyfincinema.jellyfin_cinema_mobile

import android.content.Context
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Typeface
import android.os.Build
import android.text.SpannableString
import android.text.Spanned
import android.text.TextPaint
import android.text.style.BackgroundColorSpan
import android.text.style.CharacterStyle
import android.text.style.ForegroundColorSpan
import android.util.TypedValue
import android.view.accessibility.CaptioningManager
import android.widget.FrameLayout
import androidx.annotation.OptIn
import androidx.media3.common.text.Cue
import androidx.media3.common.util.UnstableApi
import androidx.media3.ui.CaptionStyleCompat
import androidx.media3.ui.SubtitleView

internal class MobileCaptionStyle(values: Map<*, *>?) {
    private fun Map<*, *>?.read(key: String, fallback: Float, range: ClosedFloatingPointRange<Float>) =
        (this?.get(key) as? Number)?.toFloat()?.takeIf { it in range } ?: fallback

    private val primaryScale = values.read("primaryScale", .048f, .01f..1f)
    private val secondaryScale = values.read("secondaryScale", .042f, .01f..1f)
    private val minimumSize = values.read("minimumSize", 12f, 1f..30f)
    private val primaryMaximumSize = values.read("primaryMaximumSize", 30f, minimumSize..80f)
    private val secondaryMaximumSize = values.read("secondaryMaximumSize", 24f, minimumSize..80f)
    private val edgeScale = values.read("edgeScale", .105f, .01f..1f)
    private val minimumEdge = values.read("minimumEdge", .75f, .25f..2.6f)
    private val maximumEdge = values.read("maximumEdge", 2.6f, minimumEdge..8f)

    fun fontSize(heightDp: Float, secondary: Boolean) =
        if (secondary) (heightDp * secondaryScale).coerceIn(minimumSize, secondaryMaximumSize)
        else (heightDp * primaryScale).coerceIn(minimumSize, primaryMaximumSize)

    fun stroke(textPx: Float, density: Float) =
        (textPx * edgeScale).coerceIn(minimumEdge * density, maximumEdge * density)
}

/** Draw a crisp opaque stroke under the fill; neither pass draws a default box. */
@OptIn(UnstableApi::class)
internal class Media3DialogueView(
    context: Context,
    private val style: MobileCaptionStyle,
    private val secondary: Boolean = false,
) : FrameLayout(context) {
    private val outline = SubtitleView(context)
    private val fill = SubtitleView(context)
    private var appliedSystemCaptions: Boolean? = null
    private var videoHeight = 0
    private val typeface = if (Build.VERSION.SDK_INT >= 28) {
        Typeface.create(Typeface.DEFAULT, 600, false)
    } else Typeface.create("sans-serif-medium", Typeface.NORMAL)

    init {
        val params = LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT)
        addView(outline, params)
        addView(fill, LayoutParams(params))
        if (!secondary) {
            outline.setBottomPaddingFraction(.05f)
            fill.setBottomPaddingFraction(.05f)
        }
        refreshStyle()
    }

    fun usesSystemCaptions() =
        context.getSystemService(CaptioningManager::class.java)?.isEnabled == true

    fun fitVideoHeight(height: Int) {
        if (height <= 0 || height == videoHeight) return
        videoHeight = height
        applySize()
    }

    private fun applySize() {
        if (appliedSystemCaptions == true || videoHeight == 0) {
            if (secondary) fill.setFractionalTextSize(.047f) else fill.setUserDefaultTextSize()
        } else {
            val dp = style.fontSize(videoHeight / resources.displayMetrics.density, secondary)
            outline.setFixedTextSize(TypedValue.COMPLEX_UNIT_SP, dp)
            fill.setFixedTextSize(TypedValue.COMPLEX_UNIT_SP, dp)
        }
    }

    private fun refreshStyle(): Boolean {
        val system = usesSystemCaptions()
        if (appliedSystemCaptions == system) return system
        appliedSystemCaptions = system
        if (system) {
            fill.setUserDefaultStyle()
        } else {
            val transparent = CaptionStyleCompat(
                Color.WHITE, Color.TRANSPARENT, Color.TRANSPARENT,
                CaptionStyleCompat.EDGE_TYPE_NONE, Color.BLACK, typeface,
            )
            outline.setStyle(transparent)
            fill.setStyle(transparent)
        }
        applySize()
        return system
    }

    fun setCues(cues: List<Cue>) {
        if (refreshStyle()) {
            outline.setCues(emptyList())
            fill.setCues(cues)
            return
        }
        val density = resources.displayMetrics.density
        val fronts = ArrayList<Cue>(cues.size)
        val edges = ArrayList<Cue>(cues.size)
        for (cue in cues) {
            val text = cue.text
            if (text.isNullOrEmpty()) {
                fronts.add(cue)
                continue
            }
            val solid = SpannableString(text).apply {
                for (span in getSpans(0, length, ForegroundColorSpan::class.java)) {
                    val start = getSpanStart(span)
                    val end = getSpanEnd(span)
                    if (start == end) continue
                    val ink = solidCaptionInk(span.foregroundColor)
                    if (ink == span.foregroundColor) continue
                    setSpan(ForegroundColorSpan(ink), start, end, getSpanFlags(span))
                    removeSpan(span)
                }
            }
            val edged = SpannableString(solid).apply {
                // The outline pass paints only glyph shapes, never authored boxes.
                getSpans(0, length, BackgroundColorSpan::class.java).forEach(::removeSpan)
                setSpan(object : CharacterStyle() {
                    override fun updateDrawState(paint: TextPaint) {
                        // Don't reveal deliberately hidden text.
                        if (paint.alpha != 0) paint.color = Color.BLACK
                        paint.style = Paint.Style.FILL_AND_STROKE
                        paint.strokeJoin = Paint.Join.ROUND
                        paint.strokeWidth = style.stroke(paint.textSize, density)
                    }
                }, 0, length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
            }
            fronts.add(cue.buildUpon().setText(solid).build())
            edges.add(cue.buildUpon().setText(edged).clearWindowColor().build())
        }
        outline.setCues(edges)
        fill.setCues(fronts)
    }
}
