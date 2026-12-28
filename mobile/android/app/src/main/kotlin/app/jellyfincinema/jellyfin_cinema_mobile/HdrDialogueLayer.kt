package app.jellyfincinema.jellyfin_cinema_mobile

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ColorSpace
import android.hardware.DataSpace
import android.hardware.HardwareBuffer
import android.os.Build
import android.util.Half
import android.util.Log
import android.view.SurfaceControl
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import androidx.annotation.RequiresApi
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.roundToInt

/**
 * Media3 dialogue uses a separate BT.2020 PQ buffer. Neither the video
 * surface's dataspace nor the activity's brightness is changed here.
 */
@RequiresApi(Build.VERSION_CODES.UPSIDE_DOWN_CAKE)
internal class HdrDialogueLayer(
    private val video: SurfaceView,
    private val dialogue: View,
    private val active: () -> Boolean,
) : SurfaceHolder.Callback {
    private var layer: SurfaceControl? = null
    private var failed = false
    private var raster: Bitmap? = null
    private var pixels = IntArray(0)
    private val encoded = FloatArray(4)
    val submitted: Boolean get() = layer?.isValid == true
    private val draw = Runnable { update() }
    private val layout = View.OnLayoutChangeListener { _, _, _, _, _, _, _, _, _ -> schedule() }

    init {
        video.holder.addCallback(this)
        dialogue.addOnLayoutChangeListener(layout)
    }

    fun schedule() {
        dialogue.removeCallbacks(draw)
        dialogue.post(draw)
    }

    override fun surfaceCreated(holder: SurfaceHolder) = schedule()

    override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) =
        schedule()

    override fun surfaceDestroyed(holder: SurfaceHolder) {
        dialogue.removeCallbacks(draw)
        clear()
        releaseRaster()
    }

    fun close() {
        dialogue.removeCallbacks(draw)
        dialogue.removeOnLayoutChangeListener(layout)
        video.holder.removeCallback(this)
        clear()
        releaseRaster()
    }

    private fun releaseRaster() {
        raster?.recycle()
        raster = null
        pixels = IntArray(0)
    }

    private fun clear() {
        dialogue.alpha = 1f
        val current = layer ?: return
        layer = null
        try {
            if (current.isValid) {
                SurfaceControl.Transaction().use { it.reparent(current, null).apply() }
            }
        } catch (error: RuntimeException) {
            Log.w("CinemaMedia3", "Unable to detach HDR dialogue layer", error)
        } finally {
            current.release()
        }
    }

    private fun update() {
        val parent = video.surfaceControl
        if (failed || !active() || parent?.isValid != true || !video.holder.surface.isValid ||
            dialogue.width != video.width || dialogue.height != video.height ||
            dialogue.width == 0 || dialogue.height == 0) {
            clear()
            return
        }
        try {
            if (!submit(parent)) clear()
        } catch (error: RuntimeException) {
            // An unsupported buffer format/compositor must leave normal captions visible.
            failed = true
            clear()
            releaseRaster()
            Log.w("CinemaMedia3", "PQ dialogue unavailable", error)
        }
    }

    private fun submit(parent: SurfaceControl): Boolean {
        // Rasterize only on cue/layout changes; put a bound on the scratch
        // raster even on 4K screens and upload just the nontransparent rows.
        val scale = minOf(1f, 1920f / dialogue.width, 1080f / dialogue.height)
        val width = (dialogue.width * scale).roundToInt().coerceAtLeast(1)
        val height = (dialogue.height * scale).roundToInt().coerceAtLeast(1)
        val bitmap = raster?.takeIf { it.width == width && it.height == height }
            ?: Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888).also {
                releaseRaster()
                raster = it
                pixels = IntArray(width * height)
            }
        bitmap.eraseColor(Color.TRANSPARENT)
        val canvas = Canvas(bitmap)
        canvas.scale(width.toFloat() / dialogue.width, height.toFloat() / dialogue.height)
        dialogue.draw(canvas)
        bitmap.getPixels(pixels, 0, width, 0, 0, width, height)
        val first = pixels.indexOfFirst { it ushr 24 != 0 }
        if (first < 0) return false
        val top = first / width
        val bottom = pixels.indexOfLast { it ushr 24 != 0 } / width + 1
        // This bitmap is a staging allocation for raw half-floats. SurfaceControl
        // supplies the actual BT.2020 PQ interpretation to the compositor.
        val staging = Bitmap.createBitmap(
            width, bottom - top, Bitmap.Config.RGBA_F16, true,
            ColorSpace.get(ColorSpace.Named.LINEAR_EXTENDED_SRGB),
        )
        try {
            val bytes = ByteBuffer.allocate(staging.byteCount).order(ByteOrder.nativeOrder())
            for (y in top until bottom) {
                bytes.position((y - top) * staging.rowBytes)
                for (x in 0 until width) {
                    Media3CaptionPq.premultiplied(pixels[y * width + x], encoded)
                    for (value in encoded) bytes.putShort(Half.toHalf(value))
                }
            }
            bytes.rewind()
            staging.copyPixelsFromBuffer(bytes)
            val gpu = staging.copy(Bitmap.Config.HARDWARE, false) ?: return false
            var hardwareBuffer: HardwareBuffer? = null
            try {
                val buffer = gpu.hardwareBuffer.also { hardwareBuffer = it }
                if (buffer.format != HardwareBuffer.RGBA_FP16) return false
                val current = layer ?: SurfaceControl.Builder()
                    .setName("Cinema HDR dialogue").setParent(parent)
                    .setOpaque(false).setHidden(true).build().also { layer = it }
                val sx = video.width.toFloat() / width
                val sy = video.height.toFloat() / height
                SurfaceControl.Transaction().use {
                    it.setLayer(current, 1)
                        .setPosition(current, 0f, top * sy)
                        .setScale(current, sx, sy)
                        .setDataSpace(current, DataSpace.DATASPACE_BT2020_PQ)
                        .setBuffer(current, buffer)
                        .setVisibility(current, true)
                        .apply()
                }
            } finally {
                // Keep the buffer open until the hardware bitmap is recycled.
                try {
                    gpu.recycle()
                } finally {
                    hardwareBuffer?.close()
                }
            }
            dialogue.alpha = 0f
            return true
        } finally {
            staging.recycle()
        }
    }
}
