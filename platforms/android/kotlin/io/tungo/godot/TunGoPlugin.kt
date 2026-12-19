package io.tungo.godot

import android.app.Activity
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.net.VpnService
import android.net.Uri
import android.provider.DocumentsContract
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import android.util.Log
import io.tungo.vpn.BuildConfig
import io.tungo.vpn.TunGoVpnService
import io.tungo.vpn.VpnNotificationPermission
import org.godotengine.godot.Godot
import org.godotengine.godot.plugin.GodotPlugin
import org.godotengine.godot.plugin.SignalInfo
import org.godotengine.godot.plugin.UsedByGodot
import java.util.concurrent.Executors

class TunGoPlugin(godot: Godot) : GodotPlugin(godot) {
    @Volatile private var connectionData = ""
    private var bound = false
    private var pendingConnect = 0
    private var waitingForVpnPermission = false
    private var service: Messenger? = null
    private val main = Handler(Looper.getMainLooper())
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
        SignalInfo("vpn_permission", Int::class.javaObjectType, Boolean::class.javaObjectType),
        SignalInfo("logs_exported", Integer::class.java, Boolean::class.javaObjectType, String::class.java, String::class.java),
        SignalInfo("update_install_result", String::class.java, Int::class.javaObjectType, String::class.java)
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

    @UsedByGodot fun has_update_store(): Boolean =
        BuildConfig.UPDATE_CHANNEL == "fdroid" || BuildConfig.UPDATE_CHANNEL == "play"

    @UsedByGodot fun open_update_store(): Boolean {
        if (!has_update_store() || destroyed) return false
        val activity = activity ?: return false
        val fdroid = BuildConfig.UPDATE_CHANNEL == "fdroid"
        val page = Intent(Intent.ACTION_VIEW, Uri.parse("market://details?id=${context.packageName}"))
            .setPackage(if (fdroid) "org.fdroid.fdroid" else "com.android.vending")
        try {
            activity.startActivity(page)
            return true
        } catch (_: android.content.ActivityNotFoundException) {
            val url = if (fdroid) "https://jscommander.github.io/fdroid-repo/"
                else "https://play.google.com/store/apps/details?id=${context.packageName}"
            return try {
                activity.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
                true
            } catch (_: android.content.ActivityNotFoundException) {
                Log.w("TunGo", "Could not open the update store")
                false
            }
        }
    }

    @UsedByGodot fun install_update(path: String, version: String) {
        main.post {
            if (destroyed) return@post
            val host = activity
            val result = if (BuildConfig.UPDATE_CHANNEL == "github" && host != null && !host.isFinishing) {
                openUpdateInstaller(host, path, version)
            } else {
                UpdateInstallOutcome(UpdateInstallResult.UNAVAILABLE)
            }
            emitUpdateInstallResult(result.result, result.detail)
        }
    }

    private fun emitUpdateInstallResult(result: UpdateInstallResult, detail: String = "") {
        val phase = if (result.code == 0) result.name.lowercase() else ""
        emitSignal("update_install_result", phase, result.code, detail)
    }

    @UsedByGodot fun export_logs(content: String, filename: String) {
        // Snapshot before the document picker pauses the Activity. Never treat a
        // content:// URI as a filesystem path or log its URI/payload.
        val bytes = content.toByteArray(Charsets.UTF_8)
        main.post {
            if (destroyed || exportingLogs) return@post
            if (bytes.isEmpty()) {
                finishLogExport(104)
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
            } catch (error: Exception) {
                val detail = journalError(error)
                Log.w(getPluginName(), "Could not open the Android document picker: $detail")
                finishLogExport(105, diagnostic = "journal_export_picker_failed", detail = detail)
            }
        }
    }

    private fun finishLogExport(code: Int, success: Boolean = false, diagnostic: String = "", detail: String = "") {
        pendingLogExport = null
        exportingLogs = false
        if (!destroyed) emitSignal("logs_exported", code, success, diagnostic, detail)
    }

    private fun journalError(error: Throwable): String =
        generateSequence(error) { it.cause }.take(8).joinToString(" caused by ") {
            // A provider can include the granted document URI in its exception.
            it.toString().replace(Regex("""content://[^\s"'<>]+"""), "[document URI]")
        }

    private fun writeLogDocument(resultCode: Int, data: Intent?) {
        val bytes = pendingLogExport ?: return
        pendingLogExport = null
        if (resultCode == Activity.RESULT_CANCELED) {
            finishLogExport(0)
            return
        }
        if (resultCode != Activity.RESULT_OK) {
            Log.w(getPluginName(), "The Android document picker failed (result $resultCode)")
            finishLogExport(105, diagnostic = "journal_export_picker_failed", detail = "Activity result code $resultCode")
            return
        }
        val uri = data?.data
        if (uri == null) {
            Log.w(getPluginName(), "The Android document picker returned no destination")
            finishLogExport(105, diagnostic = "journal_export_no_document", detail = "RESULT_OK with no document URI")
            return
        }
        documentWriter.execute {
            var detail = ""
            val diagnostic = try {
                // ACTION_CREATE_DOCUMENT supplies a new file, so a provider
                // need not support explicit truncation ("wt").
                LogDocumentWriter.write(bytes,
                    { context.contentResolver.openOutputStream(uri, "w") },
                    { context.contentResolver.openInputStream(uri) })
                ""
            } catch (error: LogDocumentWriter.Failure) {
                detail = "${error.stage}: ${journalError(error.cause ?: error)}"
                // ACTION_CREATE_DOCUMENT creates a new document, never replaces
                // an existing one. Remove only this failed/incomplete export.
                try {
                    if (!DocumentsContract.deleteDocument(context.contentResolver, uri)) {
                        detail += "; cleanup: deleteDocument returned false"
                    }
                } catch (cleanupError: Exception) {
                    detail += "; cleanup: ${journalError(cleanupError)}"
                }
                Log.w(getPluginName(), "Journal export failed at ${error.stage}: $detail")
                if (error.cause is SecurityException) "journal_export_access_denied" else error.stage.diagnostic
            }
            val saved = diagnostic.isEmpty()
            main.post { finishLogExport(if (saved) 0 else 106, saved, diagnostic, detail) }
        }
    }

    @UsedByGodot fun prepare_connect(requestId: Int): Boolean {
        main.post {
            if (destroyed) return@post
            pendingConnect = requestId
            // Permission is app-wide. A new attempt can use the open dialog.
            if (waitingForVpnPermission) return@post
            waitingForVpnPermission = true
            val host = activity
            if (host == null || !VpnNotificationPermission.requestIfNeeded(host)) prepareVpnPermission()
        }
        return false
    }

    @UsedByGodot fun cancel_connect_permission(requestId: Int) {
        main.post {
            if (pendingConnect == requestId) pendingConnect = 0
        }
    }

    private fun prepareVpnPermission() {
        if (destroyed || !waitingForVpnPermission) return
        if (pendingConnect == 0) {
            waitingForVpnPermission = false
            return
        }
        val intent = VpnService.prepare(context)
        if (intent == null) finishPermission(true)
        else activity?.startActivityForResult(intent, 741) ?: finishPermission(false)
    }

    override fun onMainRequestPermissionsResult(requestCode: Int, permissions: Array<String>, grantResults: IntArray) {
        // A notification denial does not revoke or deny VPN permission.
        if (requestCode == VpnNotificationPermission.REQUEST_CODE) prepareVpnPermission()
    }

    private fun finishPermission(granted: Boolean) {
        if (destroyed || !waitingForVpnPermission) return
        waitingForVpnPermission = false
        val requestId = pendingConnect
        pendingConnect = 0
        if (requestId == 0) return
        if (granted) context.startForegroundService(Intent(context, TunGoVpnService::class.java))
        emitSignal("vpn_permission", requestId, granted)
    }

    override fun onMainActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == 741) finishPermission(resultCode == Activity.RESULT_OK)
        if (requestCode == 742) writeLogDocument(resultCode, data)
        if (destroyed) return
        when (requestCode) {
            UPDATE_PERMISSION_REQUEST -> {
                // Settings does not reliably return RESULT_OK; read the actual permission.
                val result = if (activity?.packageManager?.canRequestPackageInstalls() == true) {
                    UpdateInstallResult.PERMISSION_GRANTED
                } else {
                    UpdateInstallResult.PERMISSION_DENIED
                }
                emitUpdateInstallResult(result)
            }
            UPDATE_INSTALLER_REQUEST -> {
                val outcome = updateInstallerOutcome(resultCode, data)
                emitUpdateInstallResult(outcome.result, outcome.detail)
            }
        }
    }

    @UsedByGodot fun detach_ui() {
        main.post {
            if (bound) context.unbindService(connection)
            bound = false; service = null; connectionData = ""
        }
    }
    override fun onMainDestroy() {
        destroyed = true
        pendingConnect = 0
        waitingForVpnPermission = false
        // Let an accepted document write close and verify, even if the UI exits.
        pendingLogExport = null
        documentWriter.shutdown()
        detach_ui()
    }
}
