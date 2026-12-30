package io.tungo.vpn

import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import java.time.Duration

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [26, 35])
class PowerMonitorTest {
    private val context = RuntimeEnvironment.getApplication()
    private val power = shadowOf(checkNotNull(context.getSystemService(PowerManager::class.java)))
    private var elapsed = 0L
    private var uptime = 0L
    private val events = mutableListOf<Boolean>()
    private val logs = mutableListOf<String>()
    private val monitor = PowerMonitor(context, Handler(Looper.getMainLooper()),
        { events.add(it) }, { text, _ -> logs.add(text) }, { elapsed }, { uptime })

    @Before fun start() {
        power.setIsInteractive(false)
        monitor.start()
    }

    @After fun stop() = monitor.stop()

    private fun broadcast(action: String) {
        context.sendBroadcast(Intent(action))
        shadowOf(Looper.getMainLooper()).idle()
    }

    private fun sample(sleep: Long) {
        elapsed += sleep + 1000
        uptime += 1000
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofSeconds(1))
    }

    @Test fun shortSleepsDoNotAccumulateAndOnlyInteractiveWakeResumes() {
        monitor.setActive(true)
        repeat(100) { sample(9999) }
        sample(10000)
        assertTrue(events.isEmpty())
        sample(10001)
        assertTrue(logs.last().contains("sleep_ms=10001 · action=stop"))
        val count = logs.size
        sample(60000)
        assertEquals(count, logs.size)
        monitor.beforeNetworkChange()
        sample(30000)
        broadcast(PowerManager.ACTION_DEVICE_IDLE_MODE_CHANGED)
        assertTrue(logs.last().contains("action=observe_only"))
        assertEquals(listOf(true), events)
        power.setIsInteractive(true)
        broadcast(Intent.ACTION_SCREEN_ON)
        broadcast(Intent.ACTION_SCREEN_ON)
        assertEquals(listOf(true, false), events)
        assertTrue(logs.last().contains("waiting_ms=92000 · interval_sleep_ms=90000 · interval_awake_ms=2000"))
        assertTrue(logs.last().contains("deferred_network_callbacks=1"))
    }

    @Test fun networkCallbackBeforeTimerDetectsSuspendAndManualStopResetsIt() {
        monitor.setActive(true)
        elapsed += 16000
        monitor.beforeNetworkChange()
        assertEquals(listOf(true), events)
        monitor.setActive(false)
        monitor.setActive(true)
        monitor.beforeNetworkChange()
        elapsed += 12000
        power.setIsInteractive(true)
        broadcast(Intent.ACTION_SCREEN_ON)
        assertEquals(listOf(true), events)
    }

    @Test fun stoppingRemovesTimerAndReceivers() {
        monitor.setActive(true)
        monitor.stop()
        val count = logs.size
        sample(30000)
        broadcast(PowerManager.ACTION_DEVICE_IDLE_MODE_CHANGED)
        assertEquals(count, logs.size)
        assertTrue(events.isEmpty())
        monitor.start()
        monitor.setActive(true)
        sample(12000)
        assertEquals(listOf(true), events)
    }
}
