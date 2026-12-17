package app.jellyfincinema.jellyfin_cinema_mobile

import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.net.Inet4Address
import java.net.InetAddress
import java.util.UUID
import java.util.concurrent.Executors

/** Resolves a private peer on the active Wi-Fi/Ethernet, never cellular/VPN. */
internal object LanNetworkProbe {
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val processNonce = UUID.randomUUID().toString()

    fun bind(context: Context, messenger: BinaryMessenger) {
        val app = context.applicationContext
        MethodChannel(messenger, "app.jellyfincinema/lan_http").setMethodCallHandler { call, result ->
            if (call.method != "network") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val host = call.argument<String>("host")
            worker.execute {
                val route = runCatching { resolve(app, host) }.getOrNull()
                main.post { result.success(route) }
            }
        }
    }

    private fun resolve(context: Context, host: String?): Map<String, String>? {
        if (host.isNullOrEmpty() || host.length > 253 ||
            !host.matches(Regex("[a-zA-Z0-9.-]+"))) return null
        val manager = context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val network = manager.activeNetwork ?: return null
        val caps = manager.getNetworkCapabilities(network) ?: return null
        if (caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN) ||
            caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) ||
            !(caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
                caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET))) return null
        val parts = host.split('.')
        val literal = if (parts.size == 4 && parts.all {
                val number = it.toIntOrNull()
                number != null && number in 0..255 && number.toString() == it
            }) {
            InetAddress.getByAddress(parts.map { it.toInt().toByte() }.toByteArray()) as Inet4Address
        } else null
        if (literal == null && !host.any { it in 'a'..'z' || it in 'A'..'Z' }) return null
        val answers = if (literal != null) listOf(literal)
            else network.getAllByName(host).filterIsInstance<Inet4Address>()
        if (answers.isEmpty() || answers.any { !privateAddress(it) }) return null
        if (manager.activeNetwork != network) return null
        val link = manager.getLinkProperties(network) ?: return null
        val local = link.linkAddresses.filter { it.address is Inet4Address && it.prefixLength > 0 }
        // Routed home networks may reach a private server through the active
        // Wi-Fi gateway. Default IPv4 routes are valid here: public peers and
        // VPN/cellular have already been rejected, and the client pins the
        // selected private peer and the current link's source address.
        val peer = answers.sortedBy { it.hostAddress }.firstOrNull { address ->
            link.routes.any { route ->
                route.destination.address is Inet4Address && route.matches(address)
            }
        } ?: return null
        val source = local.firstOrNull { sameSubnet(it.address, peer, it.prefixLength) }
            ?: local.firstOrNull() ?: return null

        // Network handles are scoped to a boot. Do not silently restore
        // cleartext credentials across an unrelated transport after reboot.
        val boot = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N)
            Settings.Global.getInt(context.contentResolver, Settings.Global.BOOT_COUNT, -1) else -1
        val window = if (boot >= 0) "boot:$boot" else "process:$processNonce"
        return mapOf(
            "id" to "$window:${network.networkHandle}",
            "local" to (source.address.hostAddress ?: return null),
            "peer" to (peer.hostAddress ?: return null),
        )
    }

    private fun sameSubnet(left: InetAddress, right: InetAddress, bits: Int): Boolean {
        fun asInt(address: InetAddress): Int =
            address.address.fold(0) { n, b -> (n shl 8) or (b.toInt() and 255) }
        val mask = -1 shl (32 - bits)
        return (asInt(left) and mask) == (asInt(right) and mask)
    }

    private fun privateAddress(address: Inet4Address): Boolean {
        val a = address.address[0].toInt() and 255
        val b = address.address[1].toInt() and 255
        return a == 10 || (a == 172 && b in 16..31) || (a == 192 && b == 168)
    }
}
