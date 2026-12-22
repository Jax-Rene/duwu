package com.duwu.duwu_app

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build

class ReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val id = intent.getIntExtra(EXTRA_ID, 1001)
        val title = intent.getStringExtra(EXTRA_TITLE) ?: "渡物提醒"
        val body = intent.getStringExtra(EXTRA_BODY) ?: ""
        showNotificationNow(context, id, title, body)
    }

    companion object {
        private const val CHANNEL_ID = "duwu_reminders"
        private const val CHANNEL_NAME = "渡物轻提醒"
        private const val PREFS_NAME = "duwu_reminders_prefs"
        private const val KEY_IDS = "scheduled_ids"
        private const val EXTRA_ID = "reminder_id"
        private const val EXTRA_TITLE = "reminder_title"
        private const val EXTRA_BODY = "reminder_body"

        fun ensureChannel(context: Context) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                if (nm.getNotificationChannel(CHANNEL_ID) == null) {
                    val ch = NotificationChannel(
                        CHANNEL_ID,
                        CHANNEL_NAME,
                        NotificationManager.IMPORTANCE_DEFAULT
                    ).apply {
                        description = "保修到期、心愿冷静期满与耗材保养轻提醒"
                    }
                    nm.createNotificationChannel(ch)
                }
            }
        }

        fun showNotificationNow(context: Context, id: Int, title: String, body: String) {
            ensureChannel(context)
            val openIntent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
            val flags = PendingIntent.FLAG_UPDATE_CURRENT or
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0
            val contentPi = PendingIntent.getActivity(context, id, openIntent, flags)

            val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(context, CHANNEL_ID)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(context)
            }
            val notification = builder
                .setSmallIcon(R.mipmap.ic_launcher)
                .setContentTitle(title)
                .setContentText(body)
                .setStyle(Notification.BigTextStyle().bigText(body))
                .setAutoCancel(true)
                .setContentIntent(contentPi)
                .build()

            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            try {
                nm.notify(id, notification)
            } catch (_: SecurityException) {
                // Notification permission not granted yet
            }
        }

        fun syncReminders(context: Context, items: List<Map<*, *>>) {
            val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val oldIds = prefs.getStringSet(KEY_IDS, emptySet()) ?: emptySet()
            val piFlags = PendingIntent.FLAG_UPDATE_CURRENT or
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0

            // Cancel previously scheduled alarms
            for (rawId in oldIds) {
                val id = rawId.toIntOrNull() ?: continue
                val cancelIntent = Intent(context, ReminderReceiver::class.java)
                val pi = PendingIntent.getBroadcast(context, id, cancelIntent, piFlags)
                alarmManager.cancel(pi)
            }

            val nextIds = mutableSetOf<String>()
            val now = System.currentTimeMillis()
            for (raw in items) {
                val id = (raw["id"] as? Number)?.toInt() ?: continue
                val title = raw["title"] as? String ?: continue
                val body = raw["body"] as? String ?: ""
                val triggerAtMs = (raw["triggerAtMs"] as? Number)?.toLong() ?: continue
                if (triggerAtMs <= now - 60_000L) continue

                val targetMs = if (triggerAtMs < now + 15_000L) now + 15_000L else triggerAtMs
                val intent = Intent(context, ReminderReceiver::class.java).apply {
                    putExtra(EXTRA_ID, id)
                    putExtra(EXTRA_TITLE, title)
                    putExtra(EXTRA_BODY, body)
                }
                val pi = PendingIntent.getBroadcast(context, id, intent, piFlags)
                alarmManager.set(AlarmManager.RTC_WAKEUP, targetMs, pi)
                nextIds.add(id.toString())
            }

            prefs.edit().putStringSet(KEY_IDS, nextIds).apply()
        }
    }
}
