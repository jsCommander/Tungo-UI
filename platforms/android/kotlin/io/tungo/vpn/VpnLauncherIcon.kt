package io.tungo.vpn

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.util.Log

internal class VpnLauncherIcon(private val context: Context) {
    companion object {
        const val ACTIVITY = "com.godot.game.GodotApp"

        // Never address a notification to an alias that the next state can disable.
        fun openIntent(context: Context): Intent = Intent(Intent.ACTION_MAIN)
            .setComponent(ComponentName(context.packageName, ACTIVITY))
            .addCategory(Intent.CATEGORY_LAUNCHER)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED)
    }

    fun present(state: String) {
        try {
            val manager = context.packageManager
            val selected = VpnMascot.fromState(state)
            val changes = VpnMascot.entries.mapNotNull { mascot ->
                val component = ComponentName(context.packageName, mascot.launcher)
                val current = manager.getComponentEnabledSetting(component)
                val enabled = current == PackageManager.COMPONENT_ENABLED_STATE_ENABLED ||
                    (current == PackageManager.COMPONENT_ENABLED_STATE_DEFAULT && mascot == VpnMascot.SLEEP)
                val desired = mascot == selected
                if (enabled == desired) null else component to if (desired)
                    PackageManager.COMPONENT_ENABLED_STATE_ENABLED else PackageManager.COMPONENT_ENABLED_STATE_DISABLED
            }
            if (changes.isEmpty()) return
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                manager.setComponentEnabledSettings(changes.map { (component, enabled) ->
                    PackageManager.ComponentEnabledSetting(component, enabled, PackageManager.DONT_KILL_APP)
                })
            } else {
                // Enable the replacement first: there must always be a launchable icon.
                for ((component, enabled) in changes) {
                    if (enabled == PackageManager.COMPONENT_ENABLED_STATE_ENABLED)
                        manager.setComponentEnabledSetting(component, enabled, PackageManager.DONT_KILL_APP)
                }
                for ((component, enabled) in changes) {
                    if (enabled == PackageManager.COMPONENT_ENABLED_STATE_DISABLED)
                        manager.setComponentEnabledSetting(component, enabled, PackageManager.DONT_KILL_APP)
                }
            }
        } catch (error: RuntimeException) {
            // A launcher/PackageManager failure must not tear down the VPN.
            Log.w("TunGo", "Could not update the VPN launcher icon.", error)
        }
    }
}
