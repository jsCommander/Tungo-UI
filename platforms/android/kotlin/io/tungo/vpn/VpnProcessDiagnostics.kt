package io.tungo.vpn

import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.Context
import android.os.Build
import android.os.Process
import java.time.Instant
import java.util.UUID

// Service objects can come and go within one VM. Only a new VM gets a new ID.
internal object VpnProcessDiagnostics {
    private val processId = UUID.randomUUID().toString()

    // Called on binding too: the UI can restart while :vpn stays alive.
    fun reportCrashes(context: Context, log: (String, Boolean) -> Unit) {
        if (Build.VERSION.SDK_INT < 30) return
        val prefs = context.getSharedPreferences("vpn_process", Context.MODE_PRIVATE)
        val now = System.currentTimeMillis()
        val since = prefs.getLong("exit_scan", now)
        val manager = context.getSystemService(ActivityManager::class.java)
        val exits = try {
            manager.getHistoricalProcessExitReasons(context.packageName, 0, 32)
        } catch (_: RuntimeException) {
            return
        }
        for (exit in exits.sortedBy { it.timestamp }) {
            if (exit.timestamp <= since || exit.timestamp > now) continue
            val role = when (exit.processName) {
                context.packageName -> "UI"
                "${context.packageName}:vpn" -> "VPN"
                else -> continue
            }
            val reason = reasonName(exit.reason)
            if (reason in setOf("CRASH", "CRASH_NATIVE", "ANR")) {
                log("Android $role process: $reason @${exit.timestamp}", false)
            }
        }
        prefs.edit().putLong("exit_scan", now).apply()
    }

    fun record(context: Context, log: (String, Boolean) -> Unit): Int? {
        val prefs = context.getSharedPreferences("vpn_process", Context.MODE_PRIVATE)
        val previous = prefs.getString("id", null)
        val pid = Process.myPid()
        if (previous == processId) {
            log("Android VPN service recreated in existing process · pid=$pid", false)
            return null
        }
        val now = System.currentTimeMillis()
        val oldPid = prefs.getInt("pid", -1)
        val since = prefs.getLong("since", 0)
        prefs.edit().putString("id", processId).putInt("pid", pid).putLong("since", now).apply()
        log("Android VPN process detected · pid=$pid · sdk=${Build.VERSION.SDK_INT}", false)
        if (previous == null || oldPid <= 0) return null

        val exit = if (Build.VERSION.SDK_INT >= 30) {
            try {
                val manager = context.getSystemService(ActivityManager::class.java)
                val records = manager.getHistoricalProcessExitReasons(context.packageName, oldPid, 10)
                records.singleOrNull {
                    it.processName == "${context.packageName}:vpn" && it.pid == oldPid &&
                        it.timestamp in since..now
                }
            } catch (_: RuntimeException) {
                null
            }
        } else null
        val details = exit?.let {
            "reason=${reasonName(it.reason)} · status=${it.status} · exited_at=${Instant.ofEpochMilli(it.timestamp)}"
        } ?: "reason=UNKNOWN"
        log("Previous Android VPN process exited · pid=$oldPid · $details", false)
        return exit?.reason
    }

    private fun reasonName(reason: Int) = when (reason) {
        ApplicationExitInfo.REASON_EXIT_SELF -> "EXIT_SELF"
        ApplicationExitInfo.REASON_SIGNALED -> "SIGNALED"
        ApplicationExitInfo.REASON_LOW_MEMORY -> "LOW_MEMORY"
        ApplicationExitInfo.REASON_CRASH -> "CRASH"
        ApplicationExitInfo.REASON_CRASH_NATIVE -> "CRASH_NATIVE"
        ApplicationExitInfo.REASON_ANR -> "ANR"
        ApplicationExitInfo.REASON_INITIALIZATION_FAILURE -> "INITIALIZATION_FAILURE"
        ApplicationExitInfo.REASON_PERMISSION_CHANGE -> "PERMISSION_CHANGE"
        ApplicationExitInfo.REASON_EXCESSIVE_RESOURCE_USAGE -> "EXCESSIVE_RESOURCE_USAGE"
        ApplicationExitInfo.REASON_USER_REQUESTED -> "USER_REQUESTED"
        ApplicationExitInfo.REASON_USER_STOPPED -> "USER_STOPPED"
        ApplicationExitInfo.REASON_DEPENDENCY_DIED -> "DEPENDENCY_DIED"
        ApplicationExitInfo.REASON_OTHER -> "OTHER"
        ApplicationExitInfo.REASON_FREEZER -> "FREEZER"
        ApplicationExitInfo.REASON_PACKAGE_STATE_CHANGE -> "PACKAGE_STATE_CHANGE"
        ApplicationExitInfo.REASON_PACKAGE_UPDATED -> "PACKAGE_UPDATED"
        else -> "UNKNOWN($reason)"
    }
}
