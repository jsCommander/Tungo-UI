package io.tungo.vpn

import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities

internal class ExternalNetworks(
    private val report: (String) -> Unit,
    private val publish: (Boolean) -> String
) : ConnectivityManager.NetworkCallback() {
    private data class Path(val transport: String, val validated: Boolean) {
        override fun toString() = "$transport,validated=$validated"
    }
    private val paths = mutableMapOf<Network, Path>()

    fun summary() = "external_networks=${paths.size} · paths=${paths.values}"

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
        val wasEmpty = paths.isEmpty()
        val previous = if (path == null) paths.remove(network) else paths.put(network, path)
        if (previous != path) changed("onCapabilitiesChanged · previous=${previous ?: "none"} · path=${path ?: "ineligible"}", wasEmpty)
    }

    override fun onLost(network: Network) {
        val lost = paths.remove(network) ?: return
        changed("onLost · path=$lost", false)
    }

    private fun changed(trigger: String, wasEmpty: Boolean) {
        val backend = if (wasEmpty != paths.isEmpty()) publish(paths.isNotEmpty()) else "unchanged"
        report("Android network · trigger=$trigger · action=observe_only · ${summary()} · backend=$backend")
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
