package io.tungo.godot

import android.app.Activity
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.content.pm.ApplicationInfo
import android.graphics.Bitmap
import android.graphics.Canvas
import android.net.VpnService
import android.provider.DocumentsContract
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import android.util.Base64
import io.tungo.vpn.TunGoVpnService
import io.tungo.vpn.VpnNotificationPermission
import org.godotengine.godot.Godot
import org.godotengine.godot.plugin.GodotPlugin
import org.godotengine.godot.plugin.SignalInfo
import org.godotengine.godot.plugin.UsedByGodot
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

class TunGoPlugin(godot: Godot) : GodotPlugin(godot) {
    @Volatile private var connectionData = ""
    private var bound = false
    private var pendingProfile = ""
    private var service: Messenger? = null
    private val main = Handler(Looper.getMainLooper())
    private val appReader = Executors.newSingleThreadExecutor()
    private val readingApps = AtomicBoolean(false)
    private val documentWriter = Executors.newSingleThreadExecutor()
    private var pendingLogExport: ByteArray? = null
    private var exportingLogs = false
    @Volatile private var destroyed = false
    private val reply = Messenger(Handler(Looper.getMainLooper()) { message ->
        if (message.what == 1) connectionData = message.data.getString("connection", "")
        true
    })
    private val connection = object : ServiceConnection {
        override fun onServiceConnected(name: ComponentName, binder: IBinder) {
            service = Messenger(binder)
            requestConnection()
        }
        override fun onServiceDisconnected(name: ComponentName) { connectionData = ""; service = null }
    }

    override fun getPluginName() = "TunGoPlatform"
    override fun getPluginSignals() = setOf(
        SignalInfo("vpn_permission", String::class.java, Boolean::class.javaObjectType),
        SignalInfo("apps_received", String::class.java),
        SignalInfo("logs_exported", String::class.java, Boolean::class.javaObjectType)
    )

    private fun requestConnection() {
        val message = Message.obtain(null, 1).apply { replyTo = reply }
        try { service?.send(message) } catch (_: android.os.RemoteException) { connectionData = "" }
    }

    @UsedByGodot fun start_backend() {
        main.post {
            if (!bound) bound = context.bindService(Intent(context, TunGoVpnService::class.java), connection, Context.BIND_AUTO_CREATE)
            else requestConnection()
        }
    }

    @UsedByGodot fun get_connection(): String = connectionData

    @UsedByGodot fun get_density(): Double = context.resources.displayMetrics.density.toDouble()

    @UsedByGodot fun export_logs(content: String, filename: String) {
        // Snapshot before the document picker pauses the Activity. Never treat a
        // content:// URI as a filesystem path or log its URI/payload.
        val bytes = content.toByteArray(Charsets.UTF_8)
        main.post {
            if (destroyed || exportingLogs) return@post
            if (bytes.isEmpty()) {
                emitSignal("logs_exported", "Нет записей для сохранения.", false)
                return@post
            }
            exportingLogs = true
            pendingLogExport = bytes
            try {
                val host = activity ?: throw IllegalStateException("No Activity")
                host.startActivityForResult(Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = "text/plain"
                    putExtra(Intent.EXTRA_TITLE, filename)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
                }, 742)
            } catch (_: Exception) {
                finishLogExport("Не удалось открыть системное сохранение файла.")
            }
        }
    }

    private fun finishLogExport(message: String, success: Boolean = false) {
        pendingLogExport = null
        exportingLogs = false
        if (!destroyed) emitSignal("logs_exported", message, success)
    }

    private fun writeLogDocument(resultCode: Int, data: Intent?) {
        val bytes = pendingLogExport ?: return
        pendingLogExport = null
        if (resultCode != Activity.RESULT_OK) {
            finishLogExport("")
            return
        }
        val uri = data?.data
        if (uri == null) {
            finishLogExport("Android не вернул файл для сохранения журнала.")
            return
        }
        documentWriter.execute {
            val saved = try {
                LogDocumentWriter.write(bytes,
                    { context.contentResolver.openOutputStream(uri, "wt") },
                    { context.contentResolver.openInputStream(uri) })
                true
            } catch (_: Exception) {
                // ACTION_CREATE_DOCUMENT creates a new document, never replaces
                // an existing one. Remove only this failed/incomplete export.
                try { DocumentsContract.deleteDocument(context.contentResolver, uri) } catch (_: Exception) { }
                false
            }
            main.post { finishLogExport(if (saved) "Журнал сохранён." else "Не удалось записать журнал полностью. Повторите сохранение.", saved) }
        }
    }

    @UsedByGodot fun request_apps() {
        if (destroyed || !readingApps.compareAndSet(false, true)) return
        appReader.execute {
            val result = JSONObject()
            try {
                val manager = context.packageManager
                val installed = if (Build.VERSION.SDK_INT >= 33) {
                    manager.getInstalledApplications(android.content.pm.PackageManager.ApplicationInfoFlags.of(0))
                } else {
                    @Suppress("DEPRECATION")
                    manager.getInstalledApplications(0)
                }
                val apps = JSONArray()
                for (app in installed) {
                    if (Thread.currentThread().isInterrupted) break
                    if (app.packageName == context.packageName) continue
                    val launchable = manager.getLaunchIntentForPackage(app.packageName) != null
                    val entry = JSONObject().put("package_id", app.packageName)
                        .put("name", app.loadLabel(manager).toString())
                        .put("system", app.flags and (ApplicationInfo.FLAG_SYSTEM or ApplicationInfo.FLAG_UPDATED_SYSTEM_APP) != 0)
                        .put("launchable", launchable)
                    if (launchable) {
                        try {
                            val drawable = app.loadIcon(manager)
                            val bitmap = Bitmap.createBitmap(40, 40, Bitmap.Config.ARGB_8888)
                            drawable.setBounds(0, 0, 40, 40)
                            drawable.draw(Canvas(bitmap))
                            val bytes = ByteArrayOutputStream()
                            bitmap.compress(Bitmap.CompressFormat.PNG, 100, bytes)
                            bitmap.recycle()
                            entry.put("icon", Base64.encodeToString(bytes.toByteArray(), Base64.NO_WRAP))
                        } catch (_: Exception) {
                            // A missing app icon must not hide an installed package.
                        }
                    }
                    apps.put(entry)
                }
                result.put("apps", apps).put("error", "")
            } catch (_: Exception) {
                result.put("apps", JSONArray()).put("error", "Не удалось получить приложения телефона. Повторите загрузку.")
            } finally {
                readingApps.set(false)
            }
            main.post { if (!destroyed) emitSignal("apps_received", result.toString()) }
        }
    }

    @UsedByGodot fun prepare_connect(profileId: String): Boolean {
        main.post {
            if (destroyed || pendingProfile.isNotEmpty()) return@post
            pendingProfile = profileId
            val host = activity
            if (host == null || !VpnNotificationPermission.requestIfNeeded(host)) prepareVpnPermission()
        }
        return false
    }

    private fun prepareVpnPermission() {
        if (destroyed || pendingProfile.isEmpty()) return
        val intent = VpnService.prepare(context)
        if (intent == null) finishPermission(true)
        else activity?.startActivityForResult(intent, 741) ?: finishPermission(false)
    }

    override fun onMainRequestPermissionsResult(requestCode: Int, permissions: Array<String>, grantResults: IntArray) {
        // A notification denial does not revoke or deny VPN permission.
        if (requestCode == VpnNotificationPermission.REQUEST_CODE) prepareVpnPermission()
    }

    private fun finishPermission(granted: Boolean) {
        if (destroyed || pendingProfile.isEmpty()) return
        val profile = pendingProfile
        pendingProfile = ""
        if (granted) context.startForegroundService(Intent(context, TunGoVpnService::class.java))
        emitSignal("vpn_permission", profile, granted)
    }

    override fun onMainActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == 741) finishPermission(resultCode == Activity.RESULT_OK)
        if (requestCode == 742) writeLogDocument(resultCode, data)
    }

    @UsedByGodot fun detach_ui() {
        main.post {
            if (bound) context.unbindService(connection)
            bound = false; service = null; connectionData = ""
        }
    }
    override fun onMainDestroy() {
        destroyed = true
        pendingProfile = ""
        appReader.shutdownNow()
        // Let an accepted document write close and verify, even if the UI exits.
        pendingLogExport = null
        documentWriter.shutdown()
        detach_ui()
    }
}
