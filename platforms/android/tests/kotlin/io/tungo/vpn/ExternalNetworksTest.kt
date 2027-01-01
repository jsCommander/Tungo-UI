package io.tungo.vpn

import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Handler
import android.os.Looper
import java.time.Duration
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowNetwork
import org.robolectric.shadows.ShadowNetworkCapabilities

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [26, 33, 35])
class ExternalNetworksTest {
    private val events = mutableListOf<Int>()
    private val reports = mutableListOf<String>()
    private val handler = Handler(Looper.getMainLooper())
    private val monitor = ExternalNetworks(handler, report = { reports.add(it) }) {
        events.add(if (it) 1 else 0)
        "queued"
    }
    private fun advance(ms: Long) = shadowOf(handler.looper).idleFor(Duration.ofMillis(ms))
    private val mobile = ShadowNetwork.newInstance(101)
    private val wifi = ShadowNetwork.newInstance(102)

    @Test fun registrationsAreReleasedAndLateCallbacksCannotReachANewSession() {
        val context = RuntimeEnvironment.getApplication()
        val manager = shadowOf(checkNotNull(context.getSystemService(ConnectivityManager::class.java)))
        val watcher = NetworkMonitor(context, handler,
            { events.add(it); 1 }, { text, _ -> reports.add(text) })
        watcher.start()
        watcher.start()
        val callback = manager.networkCallbacks.filterIsInstance<ExternalNetworks>().single()
        callback.onCapabilitiesChanged(wifi, internet(NetworkCapabilities.TRANSPORT_WIFI))
        callback.onLost(wifi)
        watcher.stop()
        watcher.stop()
        assertEquals(false, manager.networkCallbacks.contains(callback))
        watcher.start()
        callback.onCapabilitiesChanged(wifi, internet(NetworkCapabilities.TRANSPORT_WIFI))
        advance(500)
        watcher.stop()
        assertEquals(listOf(0, 1, -1, 0, -1), events)
    }

    private fun internet(transport: Int) = ShadowNetworkCapabilities.newInstance().apply {
        shadowOf(this).addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
        shadowOf(this).addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)
        shadowOf(this).addTransportType(transport)
    }

    @Test fun lastLossIsReportedBeforeRecovery() {
        val caps = internet(NetworkCapabilities.TRANSPORT_CELLULAR)
        monitor.onCapabilitiesChanged(mobile, caps)
        monitor.onLost(mobile)
        advance(499)
        assertEquals(listOf(1), events)
        advance(1)
        monitor.onAvailable(wifi)
        assertEquals(listOf(1, 0), events)
        monitor.onCapabilitiesChanged(wifi, internet(NetworkCapabilities.TRANSPORT_WIFI))
        assertEquals(listOf(1, 0, 1), events)
    }

    @Test fun briefGapDuringHandoverDoesNotInterruptVpn() {
        monitor.onCapabilitiesChanged(wifi, internet(NetworkCapabilities.TRANSPORT_WIFI))
        monitor.onLost(wifi)
        advance(400)
        monitor.onCapabilitiesChanged(mobile, internet(NetworkCapabilities.TRANSPORT_CELLULAR))
        advance(500)
        assertEquals(listOf(1), events)
    }

    @Test fun losingInternetCapabilityStopsAttemptsUntilRecovery() {
        val caps = internet(NetworkCapabilities.TRANSPORT_WIFI)
        monitor.onCapabilitiesChanged(wifi, caps)
        shadowOf(caps).removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
        monitor.onCapabilitiesChanged(wifi, caps)
        advance(500)
        monitor.onCapabilitiesChanged(wifi, internet(NetworkCapabilities.TRANSPORT_WIFI))
        assertEquals(listOf(1, 0, 1), events)
    }

    @Test fun validationAndTransportPreferenceDoNotRestartVpn() {
        monitor.onCapabilitiesChanged(wifi, internet(NetworkCapabilities.TRANSPORT_WIFI))
        val caps = internet(NetworkCapabilities.TRANSPORT_CELLULAR)
        shadowOf(caps).addCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
        monitor.onCapabilitiesChanged(mobile, caps)
        shadowOf(caps).removeCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
        monitor.onCapabilitiesChanged(mobile, caps)
        monitor.onLost(mobile)
        advance(500)
        assertEquals(listOf(1), events)
    }

    @Test fun disablingMobileLeavesWifiOnline() {
        monitor.onCapabilitiesChanged(wifi, internet(NetworkCapabilities.TRANSPORT_WIFI))
        monitor.onCapabilitiesChanged(mobile, internet(NetworkCapabilities.TRANSPORT_CELLULAR))
        monitor.onLost(mobile)
        assertEquals(listOf(1), events)
        monitor.onLost(wifi)
        advance(500)
        assertEquals(listOf(1, 0), events)
    }
}
