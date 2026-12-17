package io.tungo.vpn

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.drawable.AdaptiveIconDrawable
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [26, 32, 33, 35])
class VpnLauncherIconTest {
    private lateinit var context: Context
    private val original = "com.godot.game.GodotAppLauncher"

    @Before fun setup() {
        context = RuntimeEnvironment.getApplication()
    }

    private fun assertLauncher(component: String) {
        val intent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER).setPackage(context.packageName)
        val activities = context.packageManager.queryIntentActivities(intent, 0)
        assertEquals("There must be exactly one launchable TunGo icon", 1, activities.size)
        val activity = activities.single().activityInfo
        assertEquals(component, activity.name)
        assertEquals(VpnNotification.ACTIVITY, activity.targetActivity)
        assertEquals(R.mipmap.frog_launcher_sleep, activity.icon)
        assertTrue(activity.loadIcon(context.packageManager) is AdaptiveIconDrawable)
        assertEquals(component, context.packageManager.getLaunchIntentForPackage(context.packageName)?.component?.className)
    }

    @Test fun installedApplicationStartsWithSleepingFrogAndOriginalLauncherEntryPoint() {
        assertLauncher(original)
    }

    @Test fun updateRestoresOriginalLauncherFromEitherLegacyAlias() {
        val manager = context.packageManager
        val originalComponent = ComponentName(context.packageName, original)
        val receiver = LauncherUpgradeReceiver()
        for (name in listOf("io.tungo.vpn.LauncherChill", "io.tungo.vpn.LauncherGrumpy")) {
            val legacy = ComponentName(context.packageName, name)
            manager.setComponentEnabledSetting(legacy, PackageManager.COMPONENT_ENABLED_STATE_ENABLED, 0)
            manager.setComponentEnabledSetting(originalComponent, PackageManager.COMPONENT_ENABLED_STATE_DISABLED, 0)
            assertLauncher(name)

            receiver.onReceive(context, Intent(Intent.ACTION_MY_PACKAGE_REPLACED))
            assertLauncher(original)
            assertEquals(PackageManager.COMPONENT_ENABLED_STATE_DEFAULT, manager.getComponentEnabledSetting(legacy))
            assertEquals(PackageManager.COMPONENT_ENABLED_STATE_DEFAULT, manager.getComponentEnabledSetting(originalComponent))
            receiver.onReceive(context, Intent(Intent.ACTION_MY_PACKAGE_REPLACED))
            assertLauncher(original)
        }
    }
}
