package io.tungo.godot

import android.app.Activity
import android.content.Intent
import android.content.pm.PackageInfo
import android.provider.Settings
import androidx.core.content.pm.PackageInfoCompat
import java.io.File
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@Suppress("DEPRECATION")
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class UpdateInstallerTest {
    @Test
    fun missingDownloadHasAnExplicitFailureAndDoesNotLaunchAnything() {
        Robolectric.buildActivity(Activity::class.java).setup().use { host ->
            val activity = host.get()
            val apk = File(activity.filesDir, "updates/download-fixture/update.apk")
            assertEquals(UpdateInstallResult.APK_MISSING, openUpdateInstaller(activity, apk.path, "0.3.35"))
            assertNull(shadowOf(activity).nextStartedActivity)
        }
    }

    @Test
    fun permissionSettingsCanBeFollowedByOpeningTheVerifiedApk() {
        Robolectric.buildActivity(Activity::class.java).setup().use { host ->
            val activity = host.get()
            val apk = File(activity.filesDir, "updates/download-fixture/update.apk")
            apk.parentFile!!.mkdirs()
            apk.createNewFile()
            val packages = activity.packageManager
            val installed = packages.getPackageInfo(activity.packageName, 0)
            shadowOf(packages).setPackageArchiveInfo(apk.canonicalPath, PackageInfo().apply {
                packageName = activity.packageName
                versionName = "0.3.35"
                versionCode = (PackageInfoCompat.getLongVersionCode(installed) + 1).toInt()
            })

            shadowOf(packages).setCanRequestPackageInstalls(false)
            assertEquals(UpdateInstallResult.WRONG_VERSION, openUpdateInstaller(activity, apk.path, "0.3.36"))
            assertNull(shadowOf(activity).nextStartedActivityForResult)
            assertEquals(UpdateInstallResult.PERMISSION_REQUESTED, openUpdateInstaller(activity, apk.path, "0.3.35"))
            val settingsRequest = shadowOf(activity).nextStartedActivityForResult
            assertEquals(UPDATE_PERMISSION_REQUEST, settingsRequest.requestCode)
            val settings = settingsRequest.intent
            assertEquals(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, settings.action)
            assertEquals(activity.packageName, settings.data?.schemeSpecificPart)

            shadowOf(packages).setCanRequestPackageInstalls(true)
            assertEquals(UpdateInstallResult.STARTED, openUpdateInstaller(activity, apk.path, "0.3.35"))
            val installRequest = shadowOf(activity).nextStartedActivityForResult
            assertEquals(UPDATE_INSTALLER_REQUEST, installRequest.requestCode)
            val installer = installRequest.intent
            assertEquals(Intent.ACTION_VIEW, installer.action)
            assertEquals("application/vnd.android.package-archive", installer.type)
            assertEquals("content", installer.data?.scheme)
            assertEquals("${activity.packageName}.updates", installer.data?.authority)
            assertNotEquals(0, installer.flags and Intent.FLAG_GRANT_READ_URI_PERMISSION)
            assertTrue(installer.getBooleanExtra(Intent.EXTRA_RETURN_RESULT, false))
        }
    }
}
