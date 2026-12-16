package io.tungo.vpn

import android.app.NotificationManager
import android.content.Intent
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.VpnService
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import android.os.ParcelFileDescriptor
import org.json.JSONException
import org.json.JSONObject
import java.io.File
import java.net.InetAddress

class TunGoVpnService : VpnService() {
    private companion object {
        // Negative openTun results are shared with cmd/android-library.
        const val TUN_PERMISSION = -2
        const val TUN_CONFIGURATION = -3
        const val TUN_SYSTEM = -4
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
    private val launcher by lazy { VpnLauncherIcon(this) }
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
        // A newly created backend has no surviving network session.
        launcher.present("disconnected")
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
        for ((key, routesKey, defaultRoute) in listOf(Triple("ipv4", "routes4", "0.0.0.0"), Triple("ipv6", "routes6", "::"))) {
            val cidr = config.optString(key)
            if (cidr.isEmpty()) continue
            val parts = cidr.split('/')
            builder.addAddress(parts[0], parts[1].toInt())
            val routes = config.optJSONArray(routesKey)
            if (routes == null || routes.length() == 0) builder.addRoute(defaultRoute, 0)
            else for (i in 0 until routes.length()) {
                val route = routes.getString(i).split('/')
                builder.addRoute(route[0], route[1].toInt())
            }
        }
        for (key in listOf("dns4", "dns6")) {
            val servers = config.optJSONArray(key) ?: continue
            for (i in 0 until servers.length()) builder.addDnsServer(servers.getString(i))
        }
        builder.establish()?.detachFd() ?: TUN_PERMISSION
    } catch (_: SecurityException) {
        TUN_PERMISSION
    } catch (_: IllegalArgumentException) {
        TUN_CONFIGURATION
    } catch (_: JSONException) {
        TUN_CONFIGURATION
    } catch (_: Exception) {
        TUN_SYSTEM
    }

    fun protectSocket(fd: Int): Boolean = protect(fd)

    @Suppress("DEPRECATION")
    fun bindAvailabilitySocket(fd: Int, source: String): Boolean {
        return try {
            val connectivity = getSystemService(ConnectivityManager::class.java)
            val address = InetAddress.getByName(source)
            val tunnel = connectivity.allNetworks.singleOrNull { network ->
                connectivity.getNetworkCapabilities(network)?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) == true &&
                    connectivity.getLinkProperties(network)?.linkAddresses?.any { it.address == address } == true
            } ?: return false
            ParcelFileDescriptor.fromFd(fd).use { tunnel.bindSocket(it.fileDescriptor) }
            true
        } catch (_: Exception) {
            false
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
            launcher.present(state)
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
        launcher.present(if (state == "error") "error" else "disconnected")
        stopForeground(STOP_FOREGROUND_REMOVE)
        super.onDestroy()
    }
}
