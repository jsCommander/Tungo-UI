package io.tungo.vpn

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.drawable.Icon
import android.os.Build

internal class VpnNotification(private val context: Context) {
    companion object {
        const val ID = 17
        const val CHANNEL = "vpn"
        const val ACTION_DISCONNECT = "io.tungo.vpn.DISCONNECT"
        const val ACTIVITY = "com.godot.game.GodotApp"
    }

    fun createChannel() {
        context.getSystemService(NotificationManager::class.java).createNotificationChannel(
            NotificationChannel(CHANNEL, context.getString(R.string.vpn_channel), NotificationManager.IMPORTANCE_LOW).apply {
                setSound(null, null)
                enableVibration(false)
                setShowBadge(false)
            }
        )
    }

    fun build(state: String): Notification {
        val text = when (state) {
            "connecting" -> R.string.vpn_connecting
            "connected" -> R.string.vpn_connected
            "reconnecting" -> R.string.vpn_reconnecting
            "restarting" -> R.string.vpn_restarting
            "waiting_for_network" -> R.string.vpn_waiting_for_network
            "waiting_for_device_wake_up" -> R.string.vpn_waiting_for_device_wake_up
            "disconnecting" -> R.string.vpn_disconnecting
            "disconnected" -> R.string.vpn_disconnected
            "error" -> R.string.vpn_error
            else -> R.string.vpn_preparing
        }
        val mascot = VpnMascot.fromState(state).notificationIcon
        val disconnect = PendingIntent.getService(context, 1,
            Intent(context, TunGoVpnService::class.java).setAction(ACTION_DISCONNECT),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val openApp = Intent(Intent.ACTION_MAIN)
            .setComponent(ComponentName(context.packageName, ACTIVITY))
            .addCategory(Intent.CATEGORY_LAUNCHER)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED)
        val open = PendingIntent.getActivity(context, 0, openApp,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val builder = Notification.Builder(context, CHANNEL)
            .setContentTitle(context.getString(R.string.vpn_title))
            .setContentText(context.getString(text))
            .setSmallIcon(mascot)
            .setCategory(Notification.CATEGORY_SERVICE)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .setContentIntent(open)
        if (state in listOf("connecting", "connected", "reconnecting", "restarting",
                "waiting_for_network", "waiting_for_device_wake_up")) {
            builder.addAction(Notification.Action.Builder(
                Icon.createWithResource(context, android.R.drawable.ic_menu_close_clear_cancel),
                context.getString(R.string.vpn_disconnect), disconnect).build())
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        }
        return builder.build()
    }
}
