package io.tungo.vpn

import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Handler
import android.os.Looper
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
    private val events = mutableListOf<Long>()
    private val reports = mutableListOf<String>()
    private val monitor = ExternalNetworks(report = { reports.add(it) }) { events.add(it); "queued" }
    private val mobile = ShadowNetwork.newInstance(101)
    private val wifi = ShadowNetwork.newInstance(102)

    @Test fun registrationsAreReleasedAndLateCallbacksCannotReachANewSession() {
        val context = RuntimeEnvironment.getApplication()
        val manager = shadowOf(checkNotNull(context.getSystemService(ConnectivityManager::class.java)))
        val watcher = NetworkMonitor(context, Handler(Looper.getMainLooper()),
            { events.add(it); 1 }, { text, _ -> reports.add(text) }, { events.add(-2L) })
        watcher.start()
        watcher.start()
        val callback = manager.networkCallbacks.filterIsInstance<ExternalNetworks>().single()
        callback.onCapabilitiesChanged(wifi, internet(NetworkCapabilities.TRANSPORT_WIFI))
        watcher.stop()
        watcher.stop()
        assertEquals(false, manager.networkCallbacks.contains(callback))
        watcher.start()
        callback.onLost(wifi)
        watcher.stop()
        assertEquals(listOf(0L, -2L, wifi.networkHandle, -1L, 0L, -1L), events)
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
        assertEquals("Android network onLost · path=cellular,validated=false · external_networks=0 · selected=none · backend=queued", reports.last())
        monitor.onAvailable(wifi)
        assertEquals(listOf(mobile.networkHandle, 0L), events)
        monitor.onCapabilitiesChanged(wifi, internet(NetworkCapabilities.TRANSPORT_WIFI))
        assertEquals(wifi.networkHandle, events.last())
    }

    @Test fun losingInternetCapabilityStopsAttemptsUntilRecovery() {
        val caps = internet(NetworkCapabilities.TRANSPORT_WIFI)
        monitor.onCapabilitiesChanged(wifi, caps)
        shadowOf(caps).removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
        monitor.onCapabilitiesChanged(wifi, caps)
        monitor.onCapabilitiesChanged(wifi, internet(NetworkCapabilities.TRANSPORT_WIFI))
        assertEquals(listOf(wifi.networkHandle, 0L, wifi.networkHandle), events)
    }

    @Test fun validatedMobileTakesOverAndFallsBackToWifi() {
        monitor.onCapabilitiesChanged(wifi, internet(NetworkCapabilities.TRANSPORT_WIFI))
        val caps = internet(NetworkCapabilities.TRANSPORT_CELLULAR)
        shadowOf(caps).addCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
        monitor.onCapabilitiesChanged(mobile, caps)
        monitor.onLost(mobile)
        assertEquals(listOf(wifi.networkHandle, mobile.networkHandle, wifi.networkHandle), events)
    }

    @Test fun disablingMobileLeavesWifiOnline() {
        monitor.onCapabilitiesChanged(wifi, internet(NetworkCapabilities.TRANSPORT_WIFI))
        monitor.onCapabilitiesChanged(mobile, internet(NetworkCapabilities.TRANSPORT_CELLULAR))
        monitor.onLost(mobile)
        assertEquals(List(3) { wifi.networkHandle }, events)
        monitor.onLost(wifi)
        assertEquals(0L, events.last())
    }
}
