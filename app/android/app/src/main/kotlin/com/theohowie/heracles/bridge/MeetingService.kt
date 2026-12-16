// SPDX-License-Identifier: GPL-3.0
package com.theohowie.heracles.bridge

import android.app.*
import android.content.Intent
import android.os.IBinder
import android.os.PowerManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

class MeetingService : Service() {
    companion object {
        private const val CHANNEL = "heracles/meeting"
        private const val ID = 41760
        private var bridge: MethodChannel? = null

        fun bind(activity: Activity, messenger: BinaryMessenger) {
            val app = activity.applicationContext
            bridge = MethodChannel(messenger, CHANNEL).apply {
                setMethodCallHandler { call, result ->
                    val intent = Intent(app, MeetingService::class.java)
                    try {
                        when (call.method) {
                            "progress" -> app.startForegroundService(
                                intent.putExtra("progress", call.arguments as String)
                            )
                            "end" -> app.stopService(intent)
                            else -> return@setMethodCallHandler result.notImplemented()
                        }
                        result.success(null)
                    } catch (e: RuntimeException) {
                        result.error("meeting_service", e.message, null)
                    }
                }
            }
        }
    }

    private var wake: PowerManager.WakeLock? = null
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val command = intent?.action
        if (command == "pause" || command == "stop") {
            bridge?.invokeMethod(command, null)
            stopSelf()
            return START_NOT_STICKY
        }
        val manager = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        manager.createNotificationChannel(NotificationChannel(
            CHANNEL, "会议进度", NotificationManager.IMPORTANCE_LOW
        ))
        val mode = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        fun action(name: String, label: String) = Notification.Action.Builder(
            null, label, PendingIntent.getService(
                this, ID, Intent(this, MeetingService::class.java).setAction(name), mode
            )
        ).build()
        val open = packageManager.getLaunchIntentForPackage(packageName)?.let {
            PendingIntent.getActivity(this, ID, it.addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP), mode)
        }
        val notification = Notification.Builder(this, CHANNEL)
            .setSmallIcon(android.R.drawable.ic_dialog_info)
            .setContentTitle("Heracles · 会议进行中")
            .setContentText(intent?.getStringExtra("progress"))
            .setContentIntent(open).setOnlyAlertOnce(true).setOngoing(true)
            .addAction(action("pause", "暂停")).addAction(action("stop", "停止")).build()
        startForeground(ID, notification)
        if (wake?.isHeld != true) {
            wake = (getSystemService(POWER_SERVICE) as PowerManager)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "Heracles:Meeting")
                .apply { acquire(60 * 60 * 1000L) }
        }
        return START_NOT_STICKY
    }

    override fun onTimeout(startId: Int, foregroundServiceType: Int) {
        bridge?.invokeMethod("pause", null)
        stopSelf()
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        bridge?.invokeMethod("pause", null)
        stopSelf()
    }

    override fun onDestroy() {
        wake?.let { if (it.isHeld) it.release() }
        super.onDestroy()
    }
}
