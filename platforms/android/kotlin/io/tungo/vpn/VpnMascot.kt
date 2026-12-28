package io.tungo.vpn

internal enum class VpnMascot(val notificationIcon: Int) {
    SLEEP(R.drawable.frog_sleep),
    CHILL(R.drawable.frog_chill),
    GRUMPY(R.drawable.frog_grumpy);

    companion object {
        fun fromState(state: String): VpnMascot = when (state) {
            "connected", "connecting", "disconnecting", "restarting" -> CHILL
            "reconnecting", "error" -> GRUMPY
            else -> SLEEP
        }
    }
}
