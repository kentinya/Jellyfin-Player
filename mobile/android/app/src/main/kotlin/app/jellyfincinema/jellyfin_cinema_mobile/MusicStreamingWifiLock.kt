package app.jellyfincinema.jellyfin_cinema_mobile

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.SystemClock

/**
 * Best-effort, service-owned Wi-Fi power lease. It never requests connectivity,
 * selects a network, or inspects media URLs, auth, SSIDs or device identifiers.
 * All state is confined to the service's main handler.
 */
@Suppress("DEPRECATION")
internal class MusicStreamingWifiLock(
    context: Context,
    private val handler: Handler,
) {
    companion object {
        private const val LEASE_MS = 60_000L
    }

    private val app = context.applicationContext
    private var manager: ConnectivityManager? = null
    private var callback: ConnectivityManager.NetworkCallback? = null
    private var lock: WifiManager.WifiLock? = null
    private var expiresAt = 0L
    private val checkExpiry = object : Runnable {
        override fun run() {
            val remaining = expiresAt - SystemClock.elapsedRealtime()
            if (remaining <= 0L) close()
            else handler.postDelayed(this, remaining)
        }
    }

    fun refresh(streaming: Boolean) {
        // API 23 does not provide a default-network callback. On Android 14+
        // the old high-performance lock maps to the screen-on/foreground-only
        // low-latency lock; don't request a lock that cannot serve this purpose.
        if (!streaming || Build.VERSION.SDK_INT !in 24..33) {
            close()
            return
        }
        expiresAt = SystemClock.elapsedRealtime() + LEASE_MS
        if (callback != null) return
        val connectivity =
            app.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager ?: return
        val listener = object : ConnectivityManager.NetworkCallback() {
            private fun routeChanged() {
                // Check the actual current default network on the service thread,
                // not synchronously inside a potentially stale callback.
                handler.post { if (callback === this) syncRoute() }
            }
            override fun onAvailable(network: Network) = routeChanged()
            override fun onLost(network: Network) = routeChanged()
            override fun onCapabilitiesChanged(network: Network, caps: NetworkCapabilities) =
                routeChanged()
        }
        manager = connectivity
        callback = listener
        if (runCatching { connectivity.registerDefaultNetworkCallback(listener) }.isFailure) {
            close()
            return
        }
        handler.postDelayed(checkExpiry, LEASE_MS)
        syncRoute()
    }

    private fun syncRoute() {
        if (expiresAt <= SystemClock.elapsedRealtime()) {
            close()
            return
        }
        val connectivity = manager ?: return
        val wifi = runCatching {
            val caps = connectivity.activeNetwork?.let { connectivity.getNetworkCapabilities(it) }
            caps != null && caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) &&
                !caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) &&
                !caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) &&
                !caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)
        }.getOrDefault(false)
        if (!wifi) {
            releaseLock()
            return
        }
        if (lock != null) return
        val manager = app.getSystemService(Context.WIFI_SERVICE) as? WifiManager ?: return
        runCatching {
            val next = manager.createWifiLock(
                WifiManager.WIFI_MODE_FULL_HIGH_PERF, "JellyfinCinema:MusicStreaming"
            )
            next.setReferenceCounted(false)
            next.acquire()
            lock = next
        }
    }

    private fun releaseLock() {
        val previous = lock
        lock = null
        runCatching { if (previous?.isHeld == true) previous.release() }
    }

    fun close() {
        expiresAt = 0L
        handler.removeCallbacks(checkExpiry)
        val listener = callback
        val connectivity = manager
        callback = null
        manager = null
        if (listener != null && connectivity != null) {
            runCatching { connectivity.unregisterNetworkCallback(listener) }
        }
        releaseLock()
    }
}
