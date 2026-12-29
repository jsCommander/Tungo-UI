package io.tungo.vpn

import android.net.NetworkCapabilities
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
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
