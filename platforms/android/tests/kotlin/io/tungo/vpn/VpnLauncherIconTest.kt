package io.tungo.vpn

import android.content.Context
import android.content.Intent
import android.graphics.drawable.AdaptiveIconDrawable
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [26, 32, 33, 35])
class VpnLauncherIconTest {
    private lateinit var context: Context
    private lateinit var launcher: VpnLauncherIcon

    @Before fun setup() {
        context = RuntimeEnvironment.getApplication()
        launcher = VpnLauncherIcon(context)
    }

    private fun assertLauncher(component: String, icon: Int) {
        val intent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER).setPackage(context.packageName)
        val activities = context.packageManager.queryIntentActivities(intent, 0)
        assertEquals("There must be exactly one launchable TunGo icon", 1, activities.size)
        val activity = activities.single().activityInfo
        assertEquals(component, activity.name)
        assertEquals(VpnLauncherIcon.ACTIVITY, activity.targetActivity)
        assertEquals(icon, activity.icon)
        assertTrue(activity.loadIcon(context.packageManager) is AdaptiveIconDrawable)
        assertEquals(component, context.packageManager.getLaunchIntentForPackage(context.packageName)?.component?.className)
    }

    @Test fun installedApplicationStartsWithSleepingFrogAndOriginalLauncherEntryPoint() {
        assertLauncher("com.godot.game.GodotAppLauncher", R.mipmap.frog_launcher_sleep)
    }

    @Test fun backendStateChangesTheSingleLauncherIconWithoutAnActivity() {
        for ((state, component, icon) in listOf(
            Triple("connecting", "io.tungo.vpn.LauncherChill", R.mipmap.frog_launcher_chill),
            Triple("connected", "io.tungo.vpn.LauncherChill", R.mipmap.frog_launcher_chill),
            Triple("reconnecting", "io.tungo.vpn.LauncherGrumpy", R.mipmap.frog_launcher_grumpy),
            Triple("connected", "io.tungo.vpn.LauncherChill", R.mipmap.frog_launcher_chill),
            Triple("disconnecting", "io.tungo.vpn.LauncherChill", R.mipmap.frog_launcher_chill),
            Triple("disconnected", "com.godot.game.GodotAppLauncher", R.mipmap.frog_launcher_sleep),
            Triple("error", "io.tungo.vpn.LauncherGrumpy", R.mipmap.frog_launcher_grumpy),
            Triple("preparing", "com.godot.game.GodotAppLauncher", R.mipmap.frog_launcher_sleep)
        )) {
            launcher.present(state)
            assertLauncher(component, icon)
            launcher.present(state)
            assertLauncher(component, icon)
        }
    }

    @Test fun existingNotificationStillOpensTheRealActivityAfterItsLauncherAliasChanges() {
        val notifications = VpnNotification(context)
        notifications.createChannel()
        val pending = notifications.build("connected").contentIntent
        for (state in listOf("connected", "reconnecting", "disconnected", "error")) {
            launcher.present(state)
            val intent = shadowOf(pending).savedIntent
            assertEquals(VpnLauncherIcon.ACTIVITY, intent.component?.className)
            assertEquals(context.packageName, intent.component?.packageName)
            assertNotNull(context.packageManager.resolveActivity(intent, 0))
            assertTrue(context.packageManager.getActivityInfo(intent.component!!, 0).enabled)
        }
    }
}
