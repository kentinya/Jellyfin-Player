package app.jellyfincinema.jellyfin_cinema_mobile

import kotlin.math.pow

/** Encodes the Media3 subtitle layer's diffuse white, not the video output. */
internal object Media3CaptionPq {
    const val whiteNits = 300

    private val linear = DoubleArray(256) {
        val v = it / 255.0
        if (v <= .04045) v / 12.92 else ((v + .055) / 1.055).pow(2.4)
    }
    private val gray = FloatArray(256) { signal(linear[it] * whiteNits) }

    fun signal(nits: Double): Float {
        if (nits <= 0) return 0f
        val y = (nits.coerceAtMost(10_000.0) / 10_000.0).pow(2610.0 / 16384.0)
        return ((3424.0 / 4096.0 + (2413.0 / 128.0) * y) /
            (1.0 + (2392.0 / 128.0) * y)).pow(2523.0 / 32.0).toFloat()
    }

    fun premultiplied(argb: Int, out: FloatArray) {
        val alpha = (argb ushr 24) / 255f
        val r = argb ushr 16 and 255
        val g = argb ushr 8 and 255
        val b = argb and 255
        if (alpha == 0f || (r == g && g == b)) {
            val pq = gray[r] * alpha
            out[0] = pq
            out[1] = pq
            out[2] = pq
        } else {
            // Convert linear sRGB (Rec.709 primaries) to linear BT.2020.
            val lr = linear[r]
            val lg = linear[g]
            val lb = linear[b]
            out[0] = signal((.627404 * lr + .329283 * lg + .043313 * lb) * whiteNits) * alpha
            out[1] = signal((.069097 * lr + .919540 * lg + .011363 * lb) * whiteNits) * alpha
            out[2] = signal((.016391 * lr + .088013 * lg + .895595 * lb) * whiteNits) * alpha
        }
        out[3] = alpha
    }
}
