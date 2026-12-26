package app.jellyfincinema.jellyfin_cinema_mobile

import kotlin.math.abs
import kotlin.math.roundToInt

/** Prefer a precise integer cadence; a near match must beat a non-matching baseline. */
internal fun selectRefreshMode(fps: Double, currentHz: Double, modes: List<Pair<Int, Double>>): Int? {
    if (!fps.isFinite() || fps !in 1.0..1000.0 ||
        !currentHz.isFinite() || currentHz <= 0) return null
    fun error(hz: Double): Double {
        val ratio = hz / fps
        if (!ratio.isFinite() || ratio < 0.998 || ratio > 1000) return Double.POSITIVE_INFINITY
        return abs(ratio / ratio.roundToInt() - 1)
    }
    val exact = 0.0002
    val near = 0.002
    val currentError = error(currentHz)
    if (currentError <= exact) return null
    return modes.asSequence()
        .filter { (_, hz) ->
            val e = error(hz)
            e <= exact || (e <= near && currentError > near)
        }
        .minWithOrNull(compareBy<Pair<Int, Double>>(
            { error(it.second) > exact },
            { abs(it.second - currentHz) },
            { it.second },
            { it.first },
        ))?.first
}
