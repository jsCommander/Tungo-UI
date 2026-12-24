package io.tungo.vpn

import android.net.RouteInfo
import android.net.VpnService
import android.os.Build
import android.os.Parcel
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.util.ReflectionHelpers
import java.io.File

@RunWith(RobolectricTestRunner::class)
class VpnRoutesTest {
    @Test @Config(sdk = [32, 33, 35])
    fun dualStackPresetLeavesBinderHeadroom() {
        val preset = JSONObject(File("../../vpn-backend/services/routing/ip_routes_android.json").readText())
        val service = Robolectric.buildService(VpnService::class.java).create().get()
        val builder = service.Builder()
        val exclude = Build.VERSION.SDK_INT >= 33
        val key = if (exclude) "ExcludedRoutesV" else "TunnelRoutesV"
        builder.installRoutes(preset.getJSONArray(key + "4"), "0.0.0.0", exclude)
        builder.installRoutes(preset.getJSONArray(key + "6"), "::", exclude)
        val routes = ReflectionHelpers.getField<List<RouteInfo>>(builder, "mRoutes")
        val parcel = Parcel.obtain()
        try {
            parcel.writeTypedList(routes)
            println("API ${Build.VERSION.SDK_INT}: ${routes.size} routes, ${parcel.dataSize()} bytes")
            assertTrue("Routes must leave room for other VPN settings", parcel.dataSize() in 1..(800 * 1024))
        } finally {
            parcel.recycle()
        }
    }

    @Test @Config(sdk = [33, 35])
    fun routesBothFamiliesWithExceptions() {
        val service = Robolectric.buildService(VpnService::class.java).create().get()
        val builder = service.Builder()
        builder.installRoutes(JSONArray(listOf("127.0.0.0/8", "77.88.0.0/16")), "0.0.0.0", true)
        builder.installRoutes(JSONArray(listOf("2a02:6b8::/32")), "::", true)
        val routes = ReflectionHelpers.getField<List<RouteInfo>>(builder, "mRoutes")
        assertEquals(4, routes.size)
        assertEquals(2, routes.count { it.isDefaultRoute })
        assertEquals(setOf(16, 32), routes.filter { it.type == RouteInfo.RTN_THROW }
            .map { it.destination.prefixLength }.toSet())
    }

    @Test @Config(sdk = [32, 35])
    fun explicitProfileHasNoImplicitDefault() {
        val service = Robolectric.buildService(VpnService::class.java).create().get()
        val builder = service.Builder()
        builder.installRoutes(JSONArray(listOf("8.8.8.0/24")), "0.0.0.0", false)
        val routes = ReflectionHelpers.getField<List<RouteInfo>>(builder, "mRoutes")
        assertEquals("8.8.8.0/24", routes.single().destination.toString())
    }
}
