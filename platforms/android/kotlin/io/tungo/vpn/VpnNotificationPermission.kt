package io.tungo.vpn

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build

internal object VpnNotificationPermission {
    const val REQUEST_CODE = 743

    // Ask at the first connection, never on every reconnect. Denial only hides
    // notifications; it must not prevent starting a foreground VPN service.
    fun requestIfNeeded(activity: Activity): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            activity.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) return false
        val preferences = activity.getSharedPreferences("vpn_notifications", Context.MODE_PRIVATE)
        if (preferences.getBoolean("permission_requested", false)) return false
        preferences.edit().putBoolean("permission_requested", true).apply()
        activity.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), REQUEST_CODE)
        return true
    }
}
