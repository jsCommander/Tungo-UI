package io.tungo.vpn

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.Handler
import android.os.PowerManager
import android.os.SystemClock

// Serialize service lifecycle calls from Go with callbacks on Android's main looper.
internal class PowerMonitor(
    private val context: Context,
    private val handler: Handler,
    private val publish: (Boolean) -> Unit,
    private val log: (String, Boolean) -> Unit,
) {
    private companion object {
        const val LONG_SLEEP_MS = 10_000L
        const val SAMPLE_MS = 1_000L
    }

    private var power: PowerManager? = null
    private var active = false
    private var paused = false
    private var lastSuspendMs: Long? = null
    private val tick = Runnable { checkPower(timer = true) }
    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            checkPower()
        }
    }

    @Synchronized
    fun start() {
        if (power != null) return
        try {
            val manager = checkNotNull(context.getSystemService(PowerManager::class.java))
            val filter = IntentFilter(Intent.ACTION_SCREEN_ON).apply {
                addAction(Intent.ACTION_SCREEN_OFF)
            }
            if (Build.VERSION.SDK_INT >= 33) context.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
            else context.registerReceiver(receiver, filter)
            power = manager
            log("Android power monitor registered · interactive=${manager.isInteractive}", false)
        } catch (e: RuntimeException) {
            log("Android power monitor unavailable · reason=${e.javaClass.simpleName}", true)
        }
    }

    @Synchronized
    fun stop() {
        if (power == null) return
        setActive(false)
        context.unregisterReceiver(receiver)
        power = null
    }

    fun beforeNetworkChange() = checkPower()

    @Synchronized
    fun setActive(value: Boolean) {
        if (power == null || active == value) return
        active = value
        if (active) {
            checkPower()
        } else {
            handler.removeCallbacks(tick)
            paused = false
            lastSuspendMs = null
        }
    }

    @Synchronized
    private fun checkPower(timer: Boolean = false) {
        if (!active) return
        val manager = power ?: return
        if (manager.isInteractive) {
            handler.removeCallbacks(tick)
            lastSuspendMs = null
            if (paused) {
                paused = false
                publish(false)
            }
            return
        }
        if (paused) return

        // Screen and Doze broadcasts don't measure CPU suspend. Only elapsedRealtime
        // advances during suspend; the uptime-based Handler doesn't wake the CPU.
        val suspended = SystemClock.elapsedRealtime() - SystemClock.uptimeMillis()
        val previous = lastSuspendMs
        lastSuspendMs = suspended
        if (previous != null && suspended - previous > LONG_SLEEP_MS) {
            paused = true
            handler.removeCallbacks(tick)
            log("Android long sleep detected · sleep_ms=${suspended - previous}", false)
            publish(true)
            return
        }
        // A network callback samples immediately but keeps the existing timer.
        if (previous == null || timer) handler.postDelayed(tick, SAMPLE_MS)
    }
}
