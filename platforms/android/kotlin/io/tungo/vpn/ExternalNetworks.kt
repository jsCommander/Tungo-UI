package io.tungo.vpn

import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Handler

internal class ExternalNetworks(
    private val handler: Handler,
    private val report: (String) -> Unit,
    private val publish: (Boolean) -> String
) : ConnectivityManager.NetworkCallback() {
    private data class Path(val transport: String, val validated: Boolean) {
        override fun toString() = "$transport,validated=$validated"
    }
    private val paths = mutableMapOf<Network, Path>()
    private var online = false
    private val confirmLoss = Runnable {
        online = false
        report("Android network · trigger=loss_timeout · action=offline · ${summary()} · backend=${publish(false)}")
    }

    fun summary() = "external_networks=${paths.size} · paths=${paths.values}"

    fun stop() = handler.removeCallbacks(confirmLoss)

    override fun onAvailable(network: Network) {
        report("Android network onAvailable · awaiting capabilities · ${summary()}")
    }

    override fun onLosing(network: Network, maxMsToLive: Int) {
        report("Android network onLosing · path=${paths[network] ?: "unknown"} · remaining_ms=$maxMsToLive · ${summary()}")
    }

    override fun onBlockedStatusChanged(network: Network, blocked: Boolean) {
        report("Android network onBlockedStatusChanged · path=${paths[network] ?: "unknown"} · blocked=$blocked · ${summary()}")
    }

    // API 26+ delivers capabilities immediately after onAvailable.
    override fun onCapabilitiesChanged(network: Network, caps: NetworkCapabilities) {
        val path = describe(caps)
        val previous = if (path == null) paths.remove(network) else paths.put(network, path)
        if (previous != path) changed("onCapabilitiesChanged · previous=${previous ?: "none"} · path=${path ?: "ineligible"}")
    }

    override fun onLost(network: Network) {
        val lost = paths.remove(network) ?: return
        changed("onLost · path=$lost")
    }

    private fun changed(trigger: String) {
        val action = when {
            paths.isEmpty() -> {
                // A handover can deliver onLost before the replacement's capabilities.
                handler.postDelayed(confirmLoss, 500L)
                "defer_loss · delay_ms=500"
            }
            online -> {
                handler.removeCallbacks(confirmLoss)
                "keep_running"
            }
            else -> {
                online = true
                "online · backend=${publish(true)}"
            }
        }
        report("Android network · trigger=$trigger · action=$action · ${summary()}")
    }

    private fun describe(caps: NetworkCapabilities): Path? {
        if (!caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN) ||
            !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)) return null
        val validated = caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
        val transport = when {
            caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> "ethernet"
            caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
            caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "cellular"
            else -> "other"
        }
        return Path(transport, validated)
    }
}
