package io.tungo.vpn

import android.app.ApplicationExitInfo
import android.app.NotificationManager
import android.content.Intent
import android.content.pm.PackageManager
import android.net.IpPrefix
import android.net.VpnService
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import android.os.ParcelFileDescriptor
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
    private external fun nativeNetwork(handle: Long): Int
    private external fun nativePower(sleeping: Boolean)
    private external fun nativeDisconnect()
    private external fun nativeRestore(): Boolean
    private external fun nativeEvent(message: String, warning: Boolean = false, origin: String? = null)
    private external fun nativePlatformReady(ok: Boolean)
    private enum class Startup { FAILED, LISTENING, READY }
    private var startup = Startup.FAILED
    private var pendingRestore = false
    private var pendingBind: Int? = null

    private fun reportBind(downtime: Int) {
        if (downtime < 0) nativeEvent("Android VPN service bound")
        else nativeEvent("Android VPN service connection restored after loss · downtime_ms=$downtime", true)
    }

    // Called after migrations and journal startup. Go cancels its wait on destroy.
    fun initializePlatform(): Boolean = handler.post {
        if (destroyed) return@post
        try {
            previousExit = VpnProcessDiagnostics.record(this, ::nativeEvent)
            VpnProcessDiagnostics.reportCrashes(this, ::nativeEvent)
            powerMonitor.start()
            networkMonitor.start()
            nativeEvent("Android VPN platform initialized")
            pendingBind?.let(::reportBind)
            pendingBind = null
            startup = Startup.READY
            if (pendingRestore) {
                pendingRestore = false
                handler.removeCallbacks(startupTimeout)
                if (!canRestore() || !nativeRestore()) finishForeground()
                else if (!active) handler.postDelayed(startupTimeout, 10000)
            }
        } catch (error: RuntimeException) {
            startup = Startup.LISTENING
            Log.e("TunGoVPN", "Android platform initialization failed: ${error.javaClass.simpleName}")
            if (foreground) finishForeground()
        } finally {
            nativePlatformReady(startup == Startup.READY)
        }
    }
    private var previousExit: Int? = null
    private var active = false
    private var foreground = false
    private var destroyed = false
    private var state = "preparing"
    private val notification by lazy { VpnNotification(this) }
    private val root by lazy { File(filesDir, "backend") }
    private val handler = Handler(Looper.getMainLooper()) { message ->
        if (message.what == 1) {
            if (message.arg1 != 0) {
                val downtime = if (message.arg1 == 1) -1 else message.arg2
                if (startup == Startup.READY) {
                    VpnProcessDiagnostics.reportCrashes(this, ::nativeEvent)
                    reportBind(downtime)
                } else pendingBind = downtime
            }
            val reply = Message.obtain(null, 1)
            val discovery = if (startup != Startup.FAILED) try {
                File(root, "tungo-instance-lock.json").readText()
            } catch (_: java.io.IOException) { "" } else ""
            reply.data = Bundle().apply {
                putString("connection", discovery)
                putBoolean("startup_failed", startup == Startup.FAILED)
            }
            try { message.replyTo?.send(reply) } catch (_: android.os.RemoteException) { }
        }
        true
    }
    private val messenger = Messenger(handler)
    private val powerMonitor = PowerMonitor(this, handler, ::nativePower) { message, warning ->
        // Lifecycle calls may hold the backend lock; journal after returning.
        handler.post { if (!destroyed) nativeEvent(message, warning, "platform_monitor.power") }
    }
    private val networkMonitor = NetworkMonitor(this, handler, ::nativeNetwork,
        { message, warning -> nativeEvent(message, warning, "platform_monitor.network") },
        powerMonitor::beforeNetworkChange)
    private val startupTimeout = Runnable {
        if (!active) {
            pendingRestore = false
            nativeEvent("Android VPN service startup timed out", true)
            finishForeground()
        }
    }

    override fun onCreate() {
        super.onCreate()
        notification.createChannel()
        System.loadLibrary("tungo_service")
        root.mkdirs()
        if (nativeStart(root.path)) startup = Startup.LISTENING
        else Log.e("TunGoVPN", "source=service.android · Android VPN backend startup failed")
    }

    override fun onBind(intent: Intent?): IBinder? =
        if (intent?.action == SERVICE_INTERFACE) super.onBind(intent) else messenger.binder

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        pendingRestore = false
        if (intent?.action == VpnNotification.ACTION_DISCONNECT) {
            nativeEvent("VPN disconnect requested from Android notification")
            nativeDisconnect()
            if (!active) finishForeground()
            return START_NOT_STICKY
        }
        nativeEvent("Android VPN service start requested · null_intent=${intent == null} · flags=$flags")
        handler.removeCallbacks(startupTimeout)
        val restoring = intent == null && !active
        if (startup == Startup.FAILED) {
            finishForeground()
            return START_NOT_STICKY
        }
        showNotification()
        if (restoring && startup == Startup.LISTENING) {
            pendingRestore = true
            handler.postDelayed(startupTimeout, 40000)
            return START_STICKY
        }
        if (restoring && (!canRestore() || !nativeRestore())) {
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

    // Drop the entire cache on revocation without waiting for an in-flight establish().
    @Volatile private var tunBuilders = TunBuilderCache(this, ::reportTun)

    fun openTun(configuration: String): Int = try {
        tunBuilders.open(configuration)?.detachFd() ?: TUN_PERMISSION
    } catch (_: SecurityException) {
        TUN_PERMISSION
    } catch (_: IllegalArgumentException) {
        TUN_CONFIGURATION
    } catch (_: JSONException) {
        TUN_CONFIGURATION
    } catch (error: Exception) {
        reportTun("Android VPN setup failed · reason=${error.stackTraceToString()}", true)
        TUN_SYSTEM
    }

    // Shutdown may be waiting for openTun while holding the native service lock.
    private fun reportTun(message: String, warning: Boolean = false) {
        if (warning) Log.e("TunGoVPN", "source=service.android · $message") else Log.i("TunGoVPN", "source=service.android · $message")
        val timestamp = SystemClock.elapsedRealtime()
        handler.post {
            if (!destroyed) nativeEvent("$message · dispatch_ms=${SystemClock.elapsedRealtime() - timestamp}", warning)
        }
    }

    fun protectSocket(fd: Int): Boolean = protect(fd)

    fun setActive(active: Boolean) {
        // Stop publishing before the Android event queue clears the old session.
        powerMonitor.setActive(active)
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
            if (state == "connecting" || state == "restarting" || state == "waiting_for_network" || state == "waiting_for_device_wake_up") {
                networkMonitor.reportSnapshot(state)
            }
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
        if (pendingRestore) {
            pendingRestore = false
            finishForeground()
        }
        tunBuilders = TunBuilderCache(this, ::reportTun)
        nativeEvent("Android VPN permission revoked", true)
        nativeDisconnect()
    }

    override fun onDestroy() {
        destroyed = true
        tunBuilders = TunBuilderCache(this, ::reportTun)
        powerMonitor.stop()
        networkMonitor.stop()
        handler.removeCallbacksAndMessages(null)
        nativeEvent("Android VPN service destroyed · foreground=$foreground · active=$active")
        nativeStop()
        stopForeground(STOP_FOREGROUND_REMOVE)
        super.onDestroy()
    }
}

internal class TunBuilderCache(
    private val service: VpnService,
    private val report: (String, Boolean) -> Unit,
    private val establish: (VpnService.Builder) -> ParcelFileDescriptor? = { it.establish() }
) {
    private class Entry(
        val configuration: String,
        val builder: VpnService.Builder,
        val packages: Map<String, Boolean>
    )

    private var last: Entry? = null

    @Synchronized
    fun open(configuration: String): ParcelFileDescriptor? {
        var started = SystemClock.elapsedRealtime()
        val previous = last
        last = null
        var reason = when {
            previous == null -> "empty"
            previous.configuration != configuration -> "configuration_changed"
            previous.packages.any { (name, present) -> installed(name) != present } -> "packages_changed"
            else -> "hit"
        }
        if (previous != null && reason == "hit") {
            try {
                return applyBuilder(previous, reason, started, 0)
            } catch (error: RuntimeException) {
                if (error is SecurityException) throw error
                report("Android cached VPN builder failed · error=${error.javaClass.simpleName} · rebuilding once", true)
                started = SystemClock.elapsedRealtime()
                reason = "retry"
            }
        }
        val config = JSONObject(configuration)
        val builder = service.Builder().setSession("TunGo").setMtu(config.getInt("mtu"))
        val packages = mutableMapOf<String, Boolean>()
        val excluded = config.getJSONArray("excluded_apps")
        for (index in 0 until excluded.length()) {
            val app = excluded.getString(index)
            // Core transport sockets bypass the tunnel individually via protectSocket.
            if (app == service.packageName) continue
            // Some Android versions accept missing packages without throwing.
            if (!installed(app)) {
                packages[app] = false
                continue
            }
            packages[app] = try {
                builder.addDisallowedApplication(app)
                true
            } catch (_: PackageManager.NameNotFoundException) {
                false
            }
        }
        val excludeRoutes = config.optBoolean("exclude_routes")
        val routesStarted = SystemClock.elapsedRealtime()
        for ((key, routesKey, defaultRoute) in listOf(Triple("ipv4", "routes4", "0.0.0.0"), Triple("ipv6", "routes6", "::"))) {
            val cidr = config.optString(key)
            if (cidr.isEmpty()) continue
            val parts = cidr.split('/')
            builder.addAddress(parts[0], parts[1].toInt())
            val routes = config.optJSONArray(routesKey)
            Log.i("TunGoVPN", "source=service.android · Preparing $key routes: count=${routes?.length() ?: 0}, exclude=$excludeRoutes")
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
        return applyBuilder(Entry(configuration, builder, packages), reason,
            started, SystemClock.elapsedRealtime() - routesStarted)
    }

    private fun installed(name: String): Boolean = try {
        service.packageManager.getApplicationInfo(name, 0)
        true
    } catch (_: PackageManager.NameNotFoundException) {
        false
    }

    private fun applyBuilder(entry: Entry, reason: String, started: Long, routesMs: Long): ParcelFileDescriptor? {
        val prepared = SystemClock.elapsedRealtime()
        report("Android VpnService.establish requested · builder_cache=$reason · prepare_ms=${prepared - started} · routes_ms=$routesMs", false)
        val establishStarted = SystemClock.elapsedRealtime()
        val descriptor = try {
            establish(entry.builder)
        } catch (error: Exception) {
            val elapsed = SystemClock.elapsedRealtime() - establishStarted
            report("Android VpnService.establish failed · elapsed_ms=$elapsed · builder_cache=$reason · error=${error.javaClass.simpleName}", true)
            throw error
        }
        val elapsed = SystemClock.elapsedRealtime() - establishStarted
        report("Android VpnService.establish returned · elapsed_ms=$elapsed · success=${descriptor != null} · builder_cache=$reason", false)
        if (descriptor != null) last = entry
        return descriptor
    }
}
