package io.tungo.vpn

import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.Context
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowActivityManager.ApplicationExitInfoBuilder

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class VpnProcessDiagnosticsTest {
    @Test fun stickyRestartRespectsUserStopAndCrashReasons() {
        assertTrue(allowStickyRecovery(ApplicationExitInfo.REASON_LOW_MEMORY))
        assertTrue(allowStickyRecovery(null))
        assertFalse(allowStickyRecovery(ApplicationExitInfo.REASON_USER_REQUESTED))
        assertFalse(allowStickyRecovery(ApplicationExitInfo.REASON_USER_STOPPED))
        assertFalse(allowStickyRecovery(ApplicationExitInfo.REASON_PERMISSION_CHANGE))
        assertFalse(allowStickyRecovery(ApplicationExitInfo.REASON_CRASH_NATIVE))
        assertFalse(allowStickyRecovery(ApplicationExitInfo.REASON_ANR))
    }

    private val context: Context get() = RuntimeEnvironment.getApplication()

    private fun previousProcess() {
        context.getSharedPreferences("vpn_process", Context.MODE_PRIVATE).edit()
            .putString("id", "old").putInt("pid", 123).putLong("since", 1000).apply()
    }

    private fun record() = buildList<String> {
        VpnProcessDiagnostics.record(context) { message, _ -> add(message) }
    }

    @Test fun matchesOnlyPreviousVpnProcessAndDoesNotRepeatOnServiceRecreation() {
        previousProcess()
        val manager = shadowOf(context.getSystemService(ActivityManager::class.java))
        fun exit(name: String, timestamp: Long, reason: Int) {
            manager.addApplicationExitInfo(ApplicationExitInfoBuilder.newBuilder()
                .setPid(123).setProcessName(name).setTimestamp(timestamp)
                .setReason(reason).setDescription("private details").build())
        }
        exit("${context.packageName}:vpn", 900, ApplicationExitInfo.REASON_CRASH)
        exit(context.packageName, 1500, ApplicationExitInfo.REASON_CRASH)
        exit("${context.packageName}:vpn", 2000, ApplicationExitInfo.REASON_LOW_MEMORY)
        val event = record().last()
        assertTrue(event, event.contains("reason=LOW_MEMORY"))
        assertTrue(event.contains("exited_at=1970-01-01T00:00:02Z"))
        assertFalse(event.contains("private details"))
        assertTrue(record().single().contains("recreated in existing process"))
    }

    @Test @Config(sdk = [26, 35])
    fun missingHistoryDoesNotImplyAKill() {
        assertTrue(record().single().contains("process detected"))
        previousProcess()
        assertTrue(record().last().contains("reason=UNKNOWN"))
    }
}
