package io.tungo.vpn

import android.app.ApplicationExitInfo
import android.app.NotificationManager
import android.content.Intent
import android.content.pm.PackageManager
import android.net.IpPrefix
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.VpnService
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import android.os.SystemClock
import android.util.Log
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import java.io.File
import java.net.InetAddress

internal fun VpnService.Builder.installRoutes(routes: JSONArray?, defaultRoute: String, exclude: Boolean) {
    if (exclude) {
        require(Build.VERSION.SDK_INT >= 33 && routes != null && routes.length() > 0)
        addRoute(InetAddress.getByName(defaultRoute), 0)
        for (i in 0 until routes.length()) {
            val route = routes.getString(i).split('/')
            val address = InetAddress.getByName(route[0])
            // Android rejects loopback routes; the local table already owns them.
            if (!address.isLoopbackAddress) excludeRoute(IpPrefix(address, route[1].toInt()))
        }
    } else if (routes == null || routes.length() == 0) {
        addRoute(InetAddress.getByName(defaultRoute), 0)
    } else {
        for (i in 0 until routes.length()) {
            val route = routes.getString(i).split('/')
            addRoute(InetAddress.getByName(route[0]), route[1].toInt())
        }
    }
}

// Only called for Android's null-intent sticky restart. Older systems have
// no exit history; the backend still requires a matching interrupted request.
internal fun allowStickyRecovery(reason: Int?): Boolean = when (reason) {
    null, ApplicationExitInfo.REASON_UNKNOWN, ApplicationExitInfo.REASON_LOW_MEMORY,
    ApplicationExitInfo.REASON_SIGNALED, ApplicationExitInfo.REASON_DEPENDENCY_DIED,
    ApplicationExitInfo.REASON_FREEZER -> true
    else -> false
}

class TunGoVpnService : VpnService() {
    private companion object {
        // Negative openTun results are shared with cmd/android-library.
        const val TUN_PERMISSION = -2
        const val TUN_CONFIGURATION = -3
        const val TUN_SYSTEM = -4
    }
    private external fun nativeStart(root: String): Boolean
    private external fun nativeStop()
    private external fun nativeNetwork(handle: Long)
    private var networkMonitor: ConnectivityManager.NetworkCallback? = null

    private fun watchNetwork() {
        val manager = getSystemService(ConnectivityManager::class.java) ?: return
        val request = NetworkRequest.Builder()
            .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            .addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN).build()
        val callback = object : ConnectivityManager.NetworkCallback() {
            private fun refresh() {
                if (destroyed) return
                val paths = manager.allNetworks.mapNotNull { network ->
                    val caps = manager.getNetworkCapabilities(network) ?: return@mapNotNull null
                    if (!caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN) ||
                        !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)) return@mapNotNull null
                    var priority = if (caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)) 4 else 0
                    if (caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) priority += 2
                    if (caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)) priority += 3
                    network to priority
                }
                val active = manager.activeNetwork
                val path = paths.firstOrNull { it.first == active } ?: paths.maxByOrNull { it.second }
                nativeNetwork(path?.first?.networkHandle ?: 0L)
            }
            override fun onAvailable(network: Network) = refresh()
            override fun onLost(network: Network) = refresh()
            override fun onCapabilitiesChanged(network: Network, caps: NetworkCapabilities) = refresh()
            fun initial() = refresh()
        }
        try {
            manager.registerNetworkCallback(request, callback, handler)
            networkMonitor = callback
            callback.initial()
        } catch (_: RuntimeException) {
            nativeNetwork(-1)
            nativeEvent("Network monitor unavailable", true)
        }
    }
    private external fun nativeDisconnect()
    private external fun nativeRestore(): Boolean
    private external fun nativeEvent(message: String, warning: Boolean = false)
    private var ready = false
    private var previousExit: Int? = null
    private var active = false
    private var foreground = false
    private var destroyed = false
    private var state = "preparing"
    private val notification by lazy { VpnNotification(this) }
    private val root by lazy { File(filesDir, "backend") }
    private val handler = Handler(Looper.getMainLooper()) { message ->
        if (message.what == 1) {
            if (ready) VpnProcessDiagnostics.reportCrashes(this, ::nativeEvent)
            if (message.arg1 == 1) {
                nativeEvent("Android VPN service bound")
            } else if (message.arg1 == 2) {
                nativeEvent("Android VPN service connection restored after loss · downtime_ms=${message.arg2}", true)
            }
            val reply = Message.obtain(null, 1)
            val discovery = if (ready) try {
                File(root, "tungo-instance-lock.json").readText()
            } catch (_: java.io.IOException) { "" } else ""
            reply.data = Bundle().apply { putString("connection", discovery) }
            try { message.replyTo?.send(reply) } catch (_: android.os.RemoteException) { }
        }
        true
    }
    private val messenger = Messenger(handler)
    private val startupTimeout = Runnable {
        if (!active) {
            nativeEvent("Android VPN service startup timed out", true)
            finishForeground()
        }
    }

    override fun onCreate() {
        super.onCreate()
        notification.createChannel()
        System.loadLibrary("tungo_service")
        root.mkdirs()
        ready = nativeStart(root.path)
        if (ready) {
            watchNetwork()
            previousExit = VpnProcessDiagnostics.record(this, ::nativeEvent)
            VpnProcessDiagnostics.reportCrashes(this, ::nativeEvent)
            nativeEvent("Android VPN service created")
        } else Log.e("TunGoVPN", "Android VPN backend startup failed")
    }

    override fun onBind(intent: Intent?): IBinder? =
        if (intent?.action == SERVICE_INTERFACE) super.onBind(intent) else messenger.binder

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == VpnNotification.ACTION_DISCONNECT) {
            nativeEvent("VPN disconnect requested from Android notification")
            nativeDisconnect()
            if (!active) finishForeground()
            return START_NOT_STICKY
        }
        nativeEvent("Android VPN service start requested · null_intent=${intent == null} · flags=$flags")
        handler.removeCallbacks(startupTimeout)
        val restoring = intent == null && !active
        if (restoring && (!ready || !canRestore())) {
            finishForeground()
            return START_NOT_STICKY
        }
        showNotification()
        if (!ready || (restoring && !nativeRestore())) {
            finishForeground()
            return START_NOT_STICKY
        }
        if (!active) handler.postDelayed(startupTimeout, 10000)
        return START_STICKY
    }

    private fun canRestore(): Boolean {
        if (!allowStickyRecovery(previousExit)) {
            nativeEvent("VPN recovery skipped: previous process exit reason disallows restart")
            return false
        }
        val permitted = try {
            VpnService.prepare(this) == null
        } catch (_: RuntimeException) {
            false
        }
        if (!permitted) {
            nativeEvent("VPN recovery skipped: Android VPN permission unavailable", true)
            return false
        }
        return true
    }

    fun openTun(configuration: String): Int = try {
        val config = JSONObject(configuration)
        val builder = Builder().setSession("TunGo").setMtu(config.getInt("mtu"))
        // Keep this UID eligible for normal VPN routing. Core transport sockets
        // bypass the tunnel individually via protectSocket.
        val excluded = config.getJSONArray("excluded_apps")
        for (index in 0 until excluded.length()) {
            val app = excluded.getString(index)
            if (app == packageName) continue
            try {
                builder.addDisallowedApplication(app)
            } catch (_: PackageManager.NameNotFoundException) {
                // A preset entry may be absent, or removed since it was listed.
            }
        }
        val excludeRoutes = config.optBoolean("exclude_routes")
        val started = SystemClock.elapsedRealtime()
        for ((key, routesKey, defaultRoute) in listOf(Triple("ipv4", "routes4", "0.0.0.0"), Triple("ipv6", "routes6", "::"))) {
            val cidr = config.optString(key)
            if (cidr.isEmpty()) continue
            val parts = cidr.split('/')
            builder.addAddress(parts[0], parts[1].toInt())
            val routes = config.optJSONArray(routesKey)
            Log.i("TunGoVPN", "Preparing $key routes: count=${routes?.length() ?: 0}, exclude=$excludeRoutes")
            builder.installRoutes(routes, defaultRoute, excludeRoutes)
        }
        for (key in listOf("dns4", "dns6")) {
            val servers = config.optJSONArray(key) ?: continue
            for (i in 0 until servers.length()) {
                val server = servers.getString(i)
                builder.addDnsServer(server)
                // Preserve the core's resolver host routes even inside an excluded prefix.
                if (excludeRoutes && config.has(if (key == "dns4") "routes4" else "routes6")) {
                    builder.addRoute(server, if (key == "dns4") 32 else 128)
                }
            }
        }
        val prepared = SystemClock.elapsedRealtime()
        Log.i("TunGoVPN", "Routes ready in ${prepared - started} ms; establishing VPN")
        val descriptor = builder.establish()
        Log.i("TunGoVPN", "VPN establish returned in ${SystemClock.elapsedRealtime() - prepared} ms, success=${descriptor != null}")
        descriptor?.detachFd() ?: TUN_PERMISSION
    } catch (_: SecurityException) {
        TUN_PERMISSION
    } catch (_: IllegalArgumentException) {
        TUN_CONFIGURATION
    } catch (_: JSONException) {
        TUN_CONFIGURATION
    } catch (error: Exception) {
        Log.e("TunGoVPN", "VPN setup failed: ${error.javaClass.simpleName}, cause=${error.cause?.javaClass?.simpleName}")
        TUN_SYSTEM
    }

    fun protectSocket(fd: Int): Boolean = protect(fd)

    fun setActive(active: Boolean) {
        handler.post {
            if (destroyed) return@post
            this.active = active
            handler.removeCallbacks(startupTimeout)
            if (active) {
                // Routing restarts retain foreground ownership. All Android
                // lifecycle calls run on main, never under the backend lock.
                if (!foreground) {
                    startForegroundService(Intent(this, TunGoVpnService::class.java))
                    showNotification()
                }
            } else {
                finishForeground()
            }
        }
    }

    fun setState(state: String) {
        handler.post {
            if (destroyed || this.state == state) return@post
            this.state = state
            if (foreground) showNotification()
        }
    }

    private fun showNotification() {
        val content = notification.build(state)
        if (foreground) getSystemService(NotificationManager::class.java).notify(VpnNotification.ID, content)
        else {
            startForeground(VpnNotification.ID, content)
            foreground = true
            nativeEvent("Android VPN service entered foreground")
        }
    }

    private fun finishForeground() {
        handler.removeCallbacks(startupTimeout)
        stopForeground(STOP_FOREGROUND_REMOVE)
        if (foreground) nativeEvent("Android VPN service left foreground")
        foreground = false
        stopSelf()
    }

    override fun onRevoke() {
        nativeEvent("Android VPN permission revoked", true)
        nativeDisconnect()
    }

    override fun onDestroy() {
        destroyed = true
        networkMonitor?.let { getSystemService(ConnectivityManager::class.java)?.unregisterNetworkCallback(it) }
        nativeNetwork(-1)
        handler.removeCallbacksAndMessages(null)
        nativeEvent("Android VPN service destroyed · foreground=$foreground · active=$active")
        nativeStop()
        stopForeground(STOP_FOREGROUND_REMOVE)
        super.onDestroy()
    }
}
