package io.tungo.vpn

import android.app.NotificationManager
import android.content.Intent
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.IpPrefix
import android.net.NetworkCapabilities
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

class TunGoVpnService : VpnService() {
    private companion object {
        // Negative openTun results are shared with cmd/android-library.
        const val TUN_PERMISSION = -2
        const val TUN_CONFIGURATION = -3
        const val TUN_SYSTEM = -4

        // Shared with availability.go. JNI reserves -1 and -2 for bridge failures.
        const val AVAILABILITY_NO_NETWORKS = -3L
        const val AVAILABILITY_NO_VPN = -4L
        const val AVAILABILITY_NO_MATCH = -5L
        const val AVAILABILITY_MULTIPLE_MATCHES = -6L
        const val AVAILABILITY_MISSING_CAPABILITIES = -7L
        const val AVAILABILITY_PERMISSION = -8L
        const val AVAILABILITY_LOOKUP_FAILED = -9L
        const val AVAILABILITY_MISSING_LINK_PROPERTIES = -10L
    }
    private external fun nativeStart(root: String): Boolean
    private external fun nativeStop()
    private external fun nativeDisconnect()
    private var ready = false
    private var active = false
    private var foreground = false
    private var destroyed = false
    private var state = "preparing"
    private val notification by lazy { VpnNotification(this) }
    private val root by lazy { File(filesDir, "backend") }
    private val handler = Handler(Looper.getMainLooper()) { message ->
        if (message.what == 1) {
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
    private val startupTimeout = Runnable { if (!active) finishForeground() }

    override fun onCreate() {
        super.onCreate()
        notification.createChannel()
        System.loadLibrary("tungo_service")
        root.mkdirs()
        ready = nativeStart(root.path)
    }

    override fun onBind(intent: Intent?): IBinder? =
        if (intent?.action == SERVICE_INTERFACE) super.onBind(intent) else messenger.binder

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == VpnNotification.ACTION_DISCONNECT) {
            nativeDisconnect()
            if (!active) finishForeground()
            return START_NOT_STICKY
        }
        showNotification()
        handler.removeCallbacks(startupTimeout)
        if (!active) handler.postDelayed(startupTimeout, 10000)
        return START_NOT_STICKY
    }

    fun openTun(configuration: String): Int = try {
        val config = JSONObject(configuration)
        val builder = Builder().setSession("TunGo").setMtu(config.getInt("mtu"))
        // Keep this UID eligible for tunnel probes. Core transport sockets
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

    @Suppress("DEPRECATION")
    fun availabilityNetworkHandle(source: String): Long {
        return try {
            val connectivity = getSystemService(ConnectivityManager::class.java)
            val address = InetAddress.getByName(source)
            val networks = connectivity.allNetworks
            if (networks.isEmpty()) return AVAILABILITY_NO_NETWORKS

            var vpnVisible = false
            var missingCapabilities = false
            var missingLinkProperties = false
            var matchingHandle = 0L
            for (network in networks) {
                val capabilities = connectivity.getNetworkCapabilities(network)
                if (capabilities == null) {
                    missingCapabilities = true
                    continue
                }
                if (!capabilities.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) continue
                vpnVisible = true
                val properties = connectivity.getLinkProperties(network)
                if (properties == null) {
                    missingLinkProperties = true
                    continue
                }
                if (properties.linkAddresses.any { it.address == address }) {
                    if (matchingHandle != 0L) return AVAILABILITY_MULTIPLE_MATCHES
                    matchingHandle = network.networkHandle
                }
            }
            when {
                matchingHandle != 0L -> matchingHandle
                missingLinkProperties -> AVAILABILITY_MISSING_LINK_PROPERTIES
                missingCapabilities -> AVAILABILITY_MISSING_CAPABILITIES
                !vpnVisible -> AVAILABILITY_NO_VPN
                else -> AVAILABILITY_NO_MATCH
            }
        } catch (_: SecurityException) {
            AVAILABILITY_PERMISSION
        } catch (_: Exception) {
            AVAILABILITY_LOOKUP_FAILED
        }
    }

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
        }
    }

    private fun finishForeground() {
        handler.removeCallbacks(startupTimeout)
        stopForeground(STOP_FOREGROUND_REMOVE)
        foreground = false
        stopSelf()
    }

    override fun onRevoke() { nativeDisconnect() }

    override fun onDestroy() {
        destroyed = true
        handler.removeCallbacksAndMessages(null)
        nativeStop()
        stopForeground(STOP_FOREGROUND_REMOVE)
        super.onDestroy()
    }
}
