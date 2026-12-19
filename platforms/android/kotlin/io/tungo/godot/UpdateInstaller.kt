package io.tungo.godot

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import android.util.Log
import androidx.core.content.FileProvider
import androidx.core.content.pm.PackageInfoCompat
import java.io.File

internal const val UPDATE_PERMISSION_REQUEST = 743
internal const val UPDATE_INSTALLER_REQUEST = 744
// PackageInstaller returns this legacy status with the activity result.
internal const val EXTRA_PACKAGE_INSTALL_RESULT = "android.intent.extra.INSTALL_RESULT"

// Error numbers match Constants.ErrorCode in Godot and the public Go codes.
internal enum class UpdateInstallResult(val code: Int = 0) {
    STARTED, INSTALLER_CLOSED, PERMISSION_REQUESTED, PERMISSION_GRANTED,
    UNAVAILABLE(608),
    INVALID_LOCATION(609),
    APK_MISSING(610),
    APK_UNREADABLE(611),
    WRONG_PACKAGE(612),
    WRONG_VERSION(613),
    NOT_NEWER(614),
    APK_CHECK_FAILED(615),
    PERMISSION_DENIED(616),
    SETTINGS_FAILED(617),
    URI_FAILED(618),
    INSTALLER_MISSING(619),
    ACCESS_DENIED(620),
    LAUNCH_FAILED(621),
    REJECTED(624),
}

internal data class UpdateInstallOutcome(val result: UpdateInstallResult, val detail: String = "")

@Suppress("DEPRECATION")
internal fun openUpdateInstaller(activity: Activity, path: String, version: String): UpdateInstallOutcome {
    var failure = UpdateInstallResult.APK_CHECK_FAILED
    try {
        val root = File(activity.filesDir, "updates").canonicalFile
        val apk = File(path).canonicalFile
        if (apk.extension != "apk" || apk.parentFile?.parentFile != root) {
            return UpdateInstallOutcome(UpdateInstallResult.INVALID_LOCATION)
        }
        if (!apk.isFile || !apk.canRead()) return UpdateInstallOutcome(UpdateInstallResult.APK_MISSING)

        val packages = activity.packageManager
        val archive = packages.getPackageArchiveInfo(apk.path, 0) ?: return UpdateInstallOutcome(UpdateInstallResult.APK_UNREADABLE)
        if (archive.packageName != activity.packageName) return UpdateInstallOutcome(UpdateInstallResult.WRONG_PACKAGE)
        if (archive.versionName != version) return UpdateInstallOutcome(UpdateInstallResult.WRONG_VERSION)
        val installed = packages.getPackageInfo(activity.packageName, 0)
        if (PackageInfoCompat.getLongVersionCode(archive) <= PackageInfoCompat.getLongVersionCode(installed)) {
            return UpdateInstallOutcome(UpdateInstallResult.NOT_NEWER)
        }

        if (!packages.canRequestPackageInstalls()) {
            failure = UpdateInstallResult.SETTINGS_FAILED
            val settings = Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.fromParts("package", activity.packageName, null)
            )
            activity.startActivityForResult(settings, UPDATE_PERMISSION_REQUEST)
            return UpdateInstallOutcome(UpdateInstallResult.PERMISSION_REQUESTED)
        }

        failure = UpdateInstallResult.URI_FAILED
        val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.updates", apk)
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            putExtra(Intent.EXTRA_RETURN_RESULT, true)
        }
        failure = UpdateInstallResult.LAUNCH_FAILED
        activity.startActivityForResult(intent, UPDATE_INSTALLER_REQUEST)
        return UpdateInstallOutcome(UpdateInstallResult.STARTED)
    } catch (error: Exception) {
        // Android exceptions can contain private paths and document URIs.
        val result = when {
            failure == UpdateInstallResult.LAUNCH_FAILED && error is ActivityNotFoundException ->
                UpdateInstallResult.INSTALLER_MISSING
            error is SecurityException -> UpdateInstallResult.ACCESS_DENIED
            else -> failure
        }
        val exception = error.javaClass.simpleName.take(64).ifEmpty { "Exception" }
        val detail = "Android exception at ${failure.name.lowercase()}: $exception"
        Log.w("TunGoPlatform", "Android update ${result.code}: $detail")
        return UpdateInstallOutcome(result, detail)
    }
}

internal fun updateInstallerOutcome(activityResult: Int, data: Intent?): UpdateInstallOutcome {
    val packageStatus = data?.takeIf { it.hasExtra(EXTRA_PACKAGE_INSTALL_RESULT) }
        ?.getIntExtra(EXTRA_PACKAGE_INSTALL_RESULT, 0)
    if (activityResult == Activity.RESULT_OK || (activityResult == Activity.RESULT_CANCELED && packageStatus == null)) {
        return UpdateInstallOutcome(UpdateInstallResult.INSTALLER_CLOSED)
    }
    val detail = "Android activity result $activityResult" +
        if (packageStatus == null) "" else ", package installer status $packageStatus"
    return UpdateInstallOutcome(UpdateInstallResult.REJECTED, detail)
}
