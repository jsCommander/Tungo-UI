package io.tungo.vpn

import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager

class LauncherUpgradeReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_MY_PACKAGE_REPLACED) return

        // Android retains component overrides across APK updates. Restore the
        // original entry point before clearing either legacy launcher override.
        val manager = context.packageManager
        for (name in listOf("com.godot.game.GodotAppLauncher",
            "io.tungo.vpn.LauncherChill", "io.tungo.vpn.LauncherGrumpy")) {
            val component = ComponentName(context.packageName, name)
            if (manager.getComponentEnabledSetting(component) != PackageManager.COMPONENT_ENABLED_STATE_DEFAULT) {
                manager.setComponentEnabledSetting(component, PackageManager.COMPONENT_ENABLED_STATE_DEFAULT,
                    PackageManager.DONT_KILL_APP)
            }
        }
    }
}
