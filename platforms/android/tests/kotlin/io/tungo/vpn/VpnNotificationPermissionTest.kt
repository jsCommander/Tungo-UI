package io.tungo.vpn

import android.Manifest
import android.app.Activity
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
class VpnNotificationPermissionTest {
    @Test @Config(sdk = [26, 32])
    fun olderAndroidDoesNotRequestNotificationPermission() {
        Robolectric.buildActivity(Activity::class.java).setup().use { host ->
            assertFalse(VpnNotificationPermission.requestIfNeeded(host.get()))
            assertNull(shadowOf(host.get()).lastRequestedPermission)
        }
    }

    @Test @Config(sdk = [33, 35])
    fun firstConnectionRequestsPermissionButDenialIsNotRepeatedEvenAfterRecreation() {
        Robolectric.buildActivity(Activity::class.java).setup().use { host ->
            assertTrue(VpnNotificationPermission.requestIfNeeded(host.get()))
            val request = shadowOf(host.get()).lastRequestedPermission
            assertArrayEquals(arrayOf(Manifest.permission.POST_NOTIFICATIONS), request.requestedPermissions)
            assertEquals(VpnNotificationPermission.REQUEST_CODE, request.requestCode)
            assertFalse(VpnNotificationPermission.requestIfNeeded(host.get()))
        }
        Robolectric.buildActivity(Activity::class.java).setup().use { host ->
            assertFalse(VpnNotificationPermission.requestIfNeeded(host.get()))
            assertNull(shadowOf(host.get()).lastRequestedPermission)
        }
    }

    @Test @Config(sdk = [33, 35])
    fun grantedPermissionDoesNotPromptAgain() {
        Robolectric.buildActivity(Activity::class.java).setup().use { host ->
            shadowOf(host.get().application).grantPermissions(Manifest.permission.POST_NOTIFICATIONS)
            assertFalse(VpnNotificationPermission.requestIfNeeded(host.get()))
            assertNull(shadowOf(host.get()).lastRequestedPermission)
        }
    }
}
