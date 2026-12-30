package io.tungo.vpn

import android.net.VpnService
import android.os.ParcelFileDescriptor
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.Implementation
import org.robolectric.annotation.Implements
import org.robolectric.annotation.RealObject
import java.net.InetAddress
import java.io.File

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [32, 33, 35], shadows = [TunBuilderCacheTest.BuilderShadow::class])
class TunBuilderCacheTest {
    // The host JVM lacks Android's InetAddress.parseNumericAddress and package Binder.
    @Implements(VpnService.Builder::class)
    class BuilderShadow {
        @RealObject lateinit var builder: VpnService.Builder

        @Implementation
        fun addAddress(ip: String, prefix: Int) = builder.addAddress(InetAddress.getByName(ip), prefix)

        @Implementation
        fun addDnsServer(ip: String) = builder.addDnsServer(InetAddress.getByName(ip))

        @Implementation
        fun addRoute(ip: String, prefix: Int) = builder.addRoute(InetAddress.getByName(ip), prefix)

        @Implementation
        fun addDisallowedApplication(name: String): VpnService.Builder {
            RuntimeEnvironment.getApplication().packageManager.getApplicationInfo(name, 0)
            return builder
        }
    }

    private val service = Robolectric.buildService(VpnService::class.java).create().get()
    private val config = """{"mtu":1400,"ipv4":"10.0.0.2/24","excluded_apps":[],"dns4":["1.1.1.1"]}"""
    private val calls = mutableListOf<VpnService.Builder>()
    private val logs = mutableListOf<String>()
    private var result: () -> ParcelFileDescriptor? = ::descriptor
    private val cache = TunBuilderCache(service, { message, _ -> logs.add(message) }) {
        calls.add(it)
        result()
    }

    private fun descriptor(): ParcelFileDescriptor {
        val pipe = ParcelFileDescriptor.createPipe()
        pipe[1].close()
        return pipe[0]
    }

    @Test fun reconnectReusesOnlyLastBuilderAndAlwaysEstablishes() {
        val first = cache.open(config)!!
        first.close()
        cache.open(config)!!.use { assertNotSame(first, it) }
        assertSame(calls[0], calls[1])
        assertTrue(logs.any { "builder_cache=hit" in it && "routes_ms=0" in it })
        cache.open(config.replace("1.1.1.1", "8.8.8.8"))!!.close()
        cache.open(config)!!.close()
        assertNotSame(calls[1], calls[2])
        assertNotSame(calls[0], calls[3])
        assertNotSame(calls[2], calls[3])
    }

    @Test @Config(sdk = [35])
    fun fullPresetWithMissingAppReusesBuilder() {
        val preset = JSONObject(File("../../vpn-backend/services/routing/ip_routes_android.json").readText())
        val dual = JSONObject(config)
            .put("ipv6", "fd00::2/64")
            .put("exclude_routes", true)
            .put("routes4", preset.getJSONArray("ExcludedRoutesV4"))
            .put("routes6", preset.getJSONArray("ExcludedRoutesV6"))
        dual.getJSONArray("excluded_apps").put("io.tungo.missing")
        cache.open(dual.toString())!!.close()
        cache.open(dual.toString())!!.close()
        assertSame(calls[0], calls[1])
        assertTrue(logs.any { "builder_cache=hit" in it && "routes_ms=0" in it })
    }

    @Test fun packageChangesInvalidateUnchangedConfiguration() {
        val name = "io.tungo.example"
        val packages = shadowOf(service.packageManager)
        val app = android.content.pm.PackageInfo().apply {
            packageName = name
            applicationInfo = android.content.pm.ApplicationInfo().apply { packageName = name }
        }
        packages.installPackage(app)
        val withApp = config.replace("[]", """["$name"]""")
        cache.open(withApp)!!.close()
        packages.removePackage(name)
        cache.open(withApp)!!.close()
        assertNotSame(calls[0], calls[1])
        assertTrue(logs.any { "builder_cache=packages_changed" in it })
        packages.installPackage(app)
        cache.open(withApp)!!.close()
        assertNotSame(calls[1], calls[2])
    }

    @Test fun failedReuseRebuildsOnceAndCachesReplacement() {
        cache.open(config)!!.close()
        result = {
            if (calls.size == 2) {
                android.os.SystemClock.sleep(123)
                error("Reuse rejected")
            }
            android.os.SystemClock.sleep(45)
            descriptor()
        }
        cache.open(config)!!.close()
        assertTrue(logs.any { "establish failed · elapsed_ms=123 · builder_cache=hit" in it })
        assertTrue(logs.any { "establish returned · elapsed_ms=45 · success=true · builder_cache=retry" in it })
        cache.open(config)!!.close()
        assertSame(calls[0], calls[1])
        assertNotSame(calls[1], calls[2])
        assertSame(calls[2], calls[3])
    }

    @Test fun lostPermissionDropsCacheWithoutRetry() {
        cache.open(config)!!.close()
        result = { null }
        assertNull(cache.open(config))
        assertEquals(2, calls.size)
        result = ::descriptor
        cache.open(config)!!.close()
        assertNotSame(calls[1], calls[2])
        result = { throw SecurityException() }
        assertThrows(SecurityException::class.java) { cache.open(config) }
        assertEquals(4, calls.size)
    }
}
