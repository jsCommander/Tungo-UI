package io.tungo.vpn

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Build
import android.os.Handler
import android.provider.Settings

// All registrations and callbacks run on the service looper. ExternalNetworks
// tracks availability; this monitor owns the Android subscriptions.
internal class NetworkMonitor(
    private val context: Context,
    private val handler: Handler,
    private val publish: (Int) -> Int,
    private val log: (String, Boolean) -> Unit,
) {
    private var started = false
    private var callback: ExternalNetworks? = null
    private var watchingAirplaneMode = false
    private val airplaneModeReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (watchingAirplaneMode && intent.action == Intent.ACTION_AIRPLANE_MODE_CHANGED) {
                report("Android airplane mode changed · enabled=${airplaneMode()} · ${summary()}")
            }
        }
    }

    fun start() {
        if (started) return
        started = true
        try {
            val filter = IntentFilter(Intent.ACTION_AIRPLANE_MODE_CHANGED)
            if (Build.VERSION.SDK_INT >= 33) context.registerReceiver(airplaneModeReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
            else context.registerReceiver(airplaneModeReceiver, filter)
            watchingAirplaneMode = true
        } catch (e: RuntimeException) {
            report("Android airplane mode receiver unavailable · reason=${e.stackTraceToString()}", true)
        }
        report("Android network monitor starting · airplane_mode=${airplaneMode()} · sdk=${Build.VERSION.SDK_INT}")
        try {
            val manager = checkNotNull(context.getSystemService(ConnectivityManager::class.java))
            val request = NetworkRequest.Builder()
                .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                .addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN).build()
            lateinit var listener: ExternalNetworks
            listener = ExternalNetworks(handler, report = { if (callback === listener) report(it) }) { available ->
                if (callback !== listener) "stopped" else observe(if (available) 1 else 0)
            }
            manager.registerNetworkCallback(request, listener, handler)
            callback = listener
            // Matching networks arrive later on this looper, or never if offline.
            report("Android network monitor registered · awaiting capabilities · backend=${observe(0)}")
        } catch (e: RuntimeException) {
            report("Android network monitor unavailable · backend=${observe(-1)} · reason=${e.stackTraceToString()}", true)
        }
    }

    fun stop() {
        if (!started) return
        started = false
        if (watchingAirplaneMode) {
            watchingAirplaneMode = false
            context.unregisterReceiver(airplaneModeReceiver)
        }
        val listener = callback
        callback = null
        if (listener != null) {
            listener.stop()
            context.getSystemService(ConnectivityManager::class.java)?.unregisterNetworkCallback(listener)
        }
        report("Android network monitor stopped · backend=${observe(-1)}")
    }

    fun reportSnapshot(state: String) =
        report("Android network snapshot · state=$state · airplane_mode=${airplaneMode()} · ${summary()}")

    private fun report(message: String, warning: Boolean = false) =
        log("$message · source=platform_monitor.network", warning)

    private fun summary() = callback?.summary() ?: "monitor unavailable"

    // JNI status: -1 unknown, 0 offline, 1 at least one external network.
    private fun observe(status: Int) = when (publish(status)) {
        -1 -> "cached_without_watcher"
        0 -> "unchanged"
        else -> "queued"
    }

    private fun airplaneMode(): String = try {
        when (Settings.Global.getInt(context.contentResolver, Settings.Global.AIRPLANE_MODE_ON, -1)) {
            1 -> "true"
            0 -> "false"
            else -> "unknown"
        }
    } catch (_: SecurityException) { "unknown" }
}
