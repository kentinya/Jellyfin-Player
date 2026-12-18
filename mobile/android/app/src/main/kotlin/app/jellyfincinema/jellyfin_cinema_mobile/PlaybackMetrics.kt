package app.jellyfincinema.jellyfin_cinema_mobile

import android.net.TrafficStats
import android.os.Process
import android.os.SystemClock
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.File
import java.io.IOException

/** Pull-only counters. No service, privileged permissions, or network probes. */
internal object PlaybackMetrics {
    fun bind(messenger: BinaryMessenger) {
        MethodChannel(
            messenger,
            "app.jellyfincinema/playback_metrics",
            StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue(),
        ).setMethodCallHandler { call, result ->
            if (call.method != "snapshot") {
                result.notImplemented()
            } else {
                result.success(
                    mapOf(
                        "time" to SystemClock.elapsedRealtime(),
                        "cpu" to Process.getElapsedCpuTime(),
                        "cores" to Runtime.getRuntime().availableProcessors(),
                        "rx" to TrafficStats.getUidRxBytes(Process.myUid()),
                        "gpu" to gpuPercentage(),
                    ),
                )
            }
        }
    }

    private const val kgsl = "/sys/class/kgsl/kgsl-3d0/"
    private val whitespace = Regex("\\s+")

    private fun readCounter(path: String): String? = try {
        File(path).bufferedReader().use { reader ->
            // These fixed driver nodes return one short line.
            val line = CharArray(96)
            val count = reader.read(line)
            if (count > 0) String(line, 0, count).trim() else null
        }
    } catch (_: IOException) {
        null
    } catch (_: SecurityException) {
        null
    }

    private fun gpuPercentage(): Double? {
        // KGSL exports either a percentage or (busy, total) time for the
        // latest driver window. Never estimate from clock or video load.
        val percentage = readCounter(kgsl + "gpu_busy_percentage")
            ?.removeSuffix("%")?.trim()?.toDoubleOrNull()
        if (percentage != null && percentage in 0.0..100.0) return percentage
        val window = readCounter(kgsl + "gpubusy")?.split(whitespace)
            ?: return null
        if (window.size != 2) return null
        val busy = window[0].toLongOrNull() ?: return null
        val total = window[1].toLongOrNull() ?: return null
        return if (total > 0 && busy in 0..total) 100.0 * busy / total else null
    }
}
