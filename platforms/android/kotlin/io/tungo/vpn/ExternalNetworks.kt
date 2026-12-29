package io.tungo.vpn

import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities

internal class ExternalNetworks(
    private val report: (String) -> Unit,
    private val publish: (Long) -> String
) : ConnectivityManager.NetworkCallback() {
    private data class Path(val transport: String, val validated: Boolean, val priority: Int) {
        override fun toString() = "$transport,validated=$validated"
    }
    private val paths = mutableMapOf<Network, Path>()
    private fun best() = paths.maxByOrNull { it.value.priority }
    fun summary() = "external_networks=${paths.size} · selected=${best()?.value ?: "none"}"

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
        if (previous != path) publishBest("onCapabilitiesChanged · previous=${previous ?: "none"} · path=${path ?: "ineligible"}")
    }

    override fun onLost(network: Network) {
        val lost = paths.remove(network)
        publishBest("onLost · path=${lost ?: "unknown"}")
    }

    private fun publishBest(callback: String) {
        val result = publish(best()?.key?.networkHandle ?: 0L)
        report("Android network $callback · ${summary()} · backend=$result")
    }

    private fun describe(caps: NetworkCapabilities): Path? {
        if (!caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN) ||
            !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)) return null
        val validated = caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
        var score = if (validated) 4 else 0
        if (caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) score += 2
        if (caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)) score += 3
        val transport = when {
            caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> "ethernet"
            caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
            caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "cellular"
            else -> "other"
        }
        return Path(transport, validated, score)
    }
}
