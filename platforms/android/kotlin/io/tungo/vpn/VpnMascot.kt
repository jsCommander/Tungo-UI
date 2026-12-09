package io.tungo.vpn

internal enum class VpnMascot(val notificationIcon: Int, val launcher: String) {
    // Keep the original launcher component so existing installs retain their entry point.
    SLEEP(R.drawable.frog_sleep, "com.godot.game.GodotAppLauncher"),
    CHILL(R.drawable.frog_chill, "io.tungo.vpn.LauncherChill"),
    GRUMPY(R.drawable.frog_grumpy, "io.tungo.vpn.LauncherGrumpy");

    companion object {
        fun fromState(state: String): VpnMascot = when (state) {
            "connected", "connecting", "disconnecting" -> CHILL
            "reconnecting", "error" -> GRUMPY
            else -> SLEEP
        }
    }
}
