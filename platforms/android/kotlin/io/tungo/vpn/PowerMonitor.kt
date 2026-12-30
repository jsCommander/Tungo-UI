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
    private val elapsed: () -> Long = SystemClock::elapsedRealtime,
    private val uptime: () -> Long = SystemClock::uptimeMillis,
) {
    private companion object {
        const val LONG_SLEEP_MS = 10_000L
        const val SAMPLE_MS = 1_000L
    }

    private var power: PowerManager? = null
    @Volatile private var active = false
    private var offAt: Long? = null
    private var pausedAt: Long? = null
    private var lastElapsed = 0L
    private var lastUptime = 0L
    private var deferredNetworks = 0
    private val tick = Runnable { check("timer") }
    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (!active) return
            when (intent.action) {
                Intent.ACTION_SCREEN_ON, Intent.ACTION_SCREEN_OFF -> check("screen")
                PowerManager.ACTION_DEVICE_IDLE_MODE_CHANGED ->
                    report("Android Doze changed · idle=${power?.isDeviceIdleMode} · action=observe_only")
            }
        }
    }

    private fun report(message: String, warning: Boolean = false) =
        log("$message · source=platform_monitor.power", warning)

    @Synchronized
    fun start() {
        if (power != null) return
        try {
            val manager = checkNotNull(context.getSystemService(PowerManager::class.java))
            val filter = IntentFilter(Intent.ACTION_SCREEN_ON).apply {
                addAction(Intent.ACTION_SCREEN_OFF)
                addAction(PowerManager.ACTION_DEVICE_IDLE_MODE_CHANGED)
            }
            if (Build.VERSION.SDK_INT >= 33) context.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
            else context.registerReceiver(receiver, filter)
            power = manager
            report("Android power monitor registered · interactive=${manager.isInteractive}")
        } catch (e: RuntimeException) {
            report("Android power monitor unavailable · reason=${e.javaClass.simpleName}", true)
        }
    }

    @Synchronized
    fun stop() {
        if (power == null) return
        setActive(false)
        context.unregisterReceiver(receiver)
        power = null
    }

    fun beforeNetworkChange() = check("network")

    @Synchronized
    fun setActive(value: Boolean) {
        if (power == null || active == value) return
        active = value
        if (active) {
            check("start")
        } else {
            handler.removeCallbacks(tick)
            report("Android power sampling stopped · waiting_for_wake=${pausedAt != null} · " +
                "waiting_ms=${pausedAt?.let { elapsed() - it } ?: 0}")
            pausedAt = null
            offAt = null
        }
    }

    @Synchronized
    private fun check(trigger: String) {
        if (!active) return
        val manager = power ?: return
        val now = elapsed()
        val up = uptime()
        val off = offAt
        val paused = pausedAt
        if (manager.isInteractive) {
            if (off != null) {
                handler.removeCallbacks(tick)
                offAt = null
                pausedAt = null
                // While paused the baseline stays frozen, even across network changes.
                val awake = up - lastUptime
                val sleep = (now - lastElapsed - awake).coerceAtLeast(0)
                report("Android screen on · trigger=$trigger · elapsed_realtime_ms=$now · screen_off_ms=${now - off} · " +
                    "waiting_ms=${paused?.let { now - it } ?: 0} · interval_sleep_ms=$sleep · interval_awake_ms=$awake · " +
                    "deferred_network_callbacks=$deferredNetworks · " +
                    "action=${if (paused != null) "wake" else "keep_running"}")
                if (paused != null) publish(false)
            }
            return
        }
        if (paused != null) {
            if (trigger == "network") deferredNetworks++
            report("Android power waiting · trigger=$trigger · waiting_ms=${now - paused} · action=defer")
            return
        }
        if (off == null) {
            offAt = now
            deferredNetworks = 0
            report("Android screen off · trigger=$trigger · elapsed_realtime_ms=$now · threshold_ms=$LONG_SLEEP_MS · action=observe")
        } else {
            val interval = now - lastElapsed
            val awake = up - lastUptime
            val sleep = interval - awake
            // Ignore sub-millisecond clock read skew. A sample can span several suspends.
            if (sleep > 1) {
                val stop = sleep > LONG_SLEEP_MS
                report("Android suspend sample · trigger=$trigger · elapsed_realtime_ms=$now · elapsed_ms=$interval · uptime_ms=$awake · " +
                    "sleep_ms=$sleep · action=${if (stop) "stop" else "keep_running"}")
                if (stop) {
                    pausedAt = now
                    handler.removeCallbacks(tick)
                    lastElapsed = now
                    lastUptime = up
                    publish(true)
                    return
                }
            }
        }
        lastElapsed = now
        lastUptime = up
        // Handler uses uptime, so sampling never wakes a suspended CPU.
        if (off == null || trigger == "timer") handler.postDelayed(tick, SAMPLE_MS)
    }
}
