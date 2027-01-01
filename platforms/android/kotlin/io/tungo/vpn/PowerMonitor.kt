package io.tungo.vpn

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.PowerManager

// Screen and Doze broadcasts are diagnostic markers, not CPU suspend events.
internal class PowerMonitor(
    private val context: Context,
    private val log: (String, Boolean) -> Unit,
) : BroadcastReceiver() {
    private var registered = false

    fun start() {
        if (registered) return
        val filter = IntentFilter(Intent.ACTION_SCREEN_ON).apply {
            addAction(Intent.ACTION_SCREEN_OFF)
            addAction(PowerManager.ACTION_DEVICE_IDLE_MODE_CHANGED)
        }
        try {
            if (Build.VERSION.SDK_INT >= 33) context.registerReceiver(this, filter, Context.RECEIVER_NOT_EXPORTED)
            else context.registerReceiver(this, filter)
            registered = true
        } catch (e: RuntimeException) {
            log("Android power monitor unavailable · reason=${e.javaClass.simpleName}", true)
        }
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (!registered) return
        val power = context.getSystemService(PowerManager::class.java)
        log("Android power · trigger=${intent.action} · interactive=${power?.isInteractive} · " +
            "idle=${power?.isDeviceIdleMode} · action=observe_only", false)
    }

    fun stop() {
        if (!registered) return
        registered = false
        context.unregisterReceiver(this)
    }
}
