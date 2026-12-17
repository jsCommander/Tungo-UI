package io.tungo.vpn

import android.app.Notification
import android.app.NotificationManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [26, 33, 35])
class VpnNotificationTest {
    private lateinit var context: Context
    private lateinit var notifications: VpnNotification

    @Before fun setup() {
        context = RuntimeEnvironment.getApplication()
        notifications = VpnNotification(context)
        notifications.createChannel()
    }

    @Test fun showsBackendStatesWithoutClaimingPreparationIsConnected() {
        val expected = mapOf(
            "preparing" to "Подготовка VPN…",
            "connecting" to "Подключение к VPN…",
            "connected" to "VPN подключён",
            "reconnecting" to "Связь потеряна. Переподключение…",
            "disconnecting" to "Отключение VPN…",
            "disconnected" to "VPN отключён",
            "error" to "VPN остановлен с ошибкой. Подробнее — в приложении."
        )
        for ((state, text) in expected) {
            val notification = notifications.build(state)
            assertEquals("TunGo VPN", notification.extras.getString(Notification.EXTRA_TITLE))
            assertEquals(text, notification.extras.getString(Notification.EXTRA_TEXT))
            assertEquals(Notification.CATEGORY_SERVICE, notification.category)
            assertTrue(notification.flags and Notification.FLAG_ONGOING_EVENT != 0)
            assertTrue(notification.flags and Notification.FLAG_ONLY_ALERT_ONCE != 0)
            assertEquals(android.R.drawable.ic_lock_lock, notification.smallIcon.resId)
            assertEquals(VpnNotification.CHANNEL, notification.channelId)
        }
    }

    @Test fun activeNotificationHasExplicitImmutableServiceDisconnectAction() {
        for (state in listOf("connecting", "connected", "reconnecting")) {
            val action = notifications.build(state).actions.single()
            assertEquals("Отключить", action.title)
            val pending = shadowOf(action.actionIntent)
            assertTrue(pending.isService)
            assertTrue(pending.isImmutable)
            assertEquals(VpnNotification.ACTION_DISCONNECT, pending.savedIntent.action)
            assertEquals(ComponentName(context, TunGoVpnService::class.java), pending.savedIntent.component)
        }
        for (state in listOf("preparing", "disconnecting", "disconnected", "error")) {
            assertTrue(notifications.build(state).actions.isNullOrEmpty())
        }
    }

    @Test fun mascotReflectsBackendStateWithoutAnActivity() {
        val expected = mapOf(
            "preparing" to R.drawable.frog_sleep,
            "connecting" to R.drawable.frog_chill,
            "connected" to R.drawable.frog_chill,
            "reconnecting" to R.drawable.frog_grumpy,
            "disconnecting" to R.drawable.frog_chill,
            "disconnected" to R.drawable.frog_sleep,
            "error" to R.drawable.frog_grumpy
        )
        val manager = context.getSystemService(NotificationManager::class.java)
        for ((state, drawable) in expected) {
            manager.notify(VpnNotification.ID, notifications.build(state))
            val notification = shadowOf(manager).getNotification(VpnNotification.ID)
            val icon = notification.getLargeIcon()
            assertNotNull("Missing mascot for $state", icon)
            assertEquals("Wrong mascot for $state", drawable, icon.resId)
            assertNotNull(icon.loadDrawable(context))
            assertEquals(1, shadowOf(manager).allNotifications.size)
        }
    }

    @Test fun tappingNotificationOpensApplication() {
        val activity = ComponentName(context.packageName, VpnNotification.ACTIVITY)
        val pending = notifications.build("connected").contentIntent
        assertNotNull(pending)
        assertTrue(shadowOf(pending).isActivity)
        assertTrue(shadowOf(pending).isImmutable)
        assertEquals(activity, shadowOf(pending).savedIntent.component)
        assertTrue(context.packageManager.getActivityInfo(activity, 0).enabled)
    }

    @Test fun channelIsQuietAndDoesNotBadgeApplication() {
        val channel = context.getSystemService(NotificationManager::class.java).getNotificationChannel(VpnNotification.CHANNEL)
        assertEquals(NotificationManager.IMPORTANCE_LOW, channel.importance)
        assertNull(channel.sound)
        assertFalse(channel.shouldVibrate())
        assertFalse(channel.canShowBadge())
    }
}
