package app.jellyfincinema.jellyfin_cinema_mobile

/** Restore neutral dialogue white while retaining intentional colors and hidden spans. */
internal fun solidCaptionInk(argb: Int): Int {
    if (argb ushr 24 == 0) return argb
    val red = argb ushr 16 and 255
    val green = argb ushr 8 and 255
    val blue = argb and 255
    return if (red >= 192 && red == green && red == blue) -1 else argb or 0xff000000.toInt()
}
