package com.duwu.duwu_app

import android.Manifest
import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.content.pm.PackageManager
import android.os.Build
import java.util.Calendar
import java.util.Locale

class ReminderReceiver : BroadcastReceiver() {
    // The Flutter method channel and this non-exported receiver run on the
    // main thread. Persist only the current day and numeric IDs, never names.
    override fun onReceive(context: Context, intent: Intent) {
        if (!intent.hasExtra(EXTRA_ID)) return
        val id = intent.getIntExtra(EXTRA_ID, 0)
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        if (id.toString() !in prefs.getStringSet(KEY_IDS, emptySet()).orEmpty()) return
        // Generation zero allows previously scheduled alarms across an app upgrade.
        if (intent.getLongExtra(EXTRA_SYNC_GENERATION, 0) != prefs.getLong(KEY_SYNC_GENERATION, 0)) return
        val today = localDayKey(System.currentTimeMillis())
        if ((intent.getStringExtra(EXTRA_SCHEDULED_DAY) ?: today) != today) return
        val delivered = deliveredIds(prefs, today)
        if (id.toString() in delivered) return

        val title = intent.getStringExtra(EXTRA_TITLE) ?: "渡物提醒"
        val body = intent.getStringExtra(EXTRA_BODY) ?: ""
        if (deliverNotification(context, id, title, body)) {
            prefs.edit()
                .putString(KEY_DELIVERED_DAY, today)
                .putStringSet(KEY_DELIVERED_IDS, delivered + id.toString())
                .apply()
        }
    }

    companion object {
        private const val CHANNEL_ID = "duwu_reminders"
        private const val CHANNEL_NAME = "渡物轻提醒"
        private const val PREFS_NAME = "duwu_reminders_prefs"
        private const val KEY_IDS = "scheduled_ids"
        private const val KEY_SYNC_GENERATION = "sync_generation"
        private const val KEY_DELIVERED_DAY = "delivered_day"
        private const val KEY_DELIVERED_IDS = "delivered_ids"
        private const val EXTRA_ID = "reminder_id"
        private const val EXTRA_TITLE = "reminder_title"
        private const val EXTRA_BODY = "reminder_body"
        private const val EXTRA_SCHEDULED_DAY = "reminder_scheduled_day"
        private const val EXTRA_SYNC_GENERATION = "reminder_sync_generation"

        private fun localDayKey(timeMs: Long): String {
            val cal = Calendar.getInstance().apply { timeInMillis = timeMs }
            return String.format(Locale.US, "%04d-%02d-%02d",
                cal.get(Calendar.YEAR), cal.get(Calendar.MONTH) + 1, cal.get(Calendar.DAY_OF_MONTH))
        }

        private fun deliveredIds(prefs: SharedPreferences, today: String): Set<String> =
            if (prefs.getString(KEY_DELIVERED_DAY, null) == today) {
                prefs.getStringSet(KEY_DELIVERED_IDS, emptySet()).orEmpty()
            } else emptySet()

        fun ensureChannel(context: Context) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                    ?: return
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

        // Manual/test notification path intentionally bypasses daily deduplication state.
        fun showNotificationNow(context: Context, id: Int, title: String, body: String): Boolean =
            deliverNotification(context, id, title, body)

        private fun deliverNotification(
            context: Context,
            id: Int,
            title: String,
            body: String,
        ): Boolean {
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                ?: return false
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
                PackageManager.PERMISSION_GRANTED
            ) {
                return false
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && !nm.areNotificationsEnabled()) {
                return false
            }
            ensureChannel(context)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val channel = nm.getNotificationChannel(CHANNEL_ID)
                if (channel == null || channel.importance == NotificationManager.IMPORTANCE_NONE) {
                    return false
                }
            }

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

            return try {
                nm.notify(id, notification)
                true
            } catch (_: SecurityException) {
                // Notification permission not granted or revoked.
                false
            }
        }

        fun syncReminders(context: Context, items: List<Map<*, *>>) {
            val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager
                ?: return

            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val immutable = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0
            for (old in prefs.getStringSet(KEY_IDS, emptySet()).orEmpty()) {
                val requestCode = old.toIntOrNull() ?: continue
                val pi = PendingIntent.getBroadcast(context, requestCode, Intent(context, ReminderReceiver::class.java),
                    PendingIntent.FLAG_NO_CREATE or immutable) ?: continue
                alarmManager.cancel(pi)
            }

            val now = System.currentTimeMillis()
            val today = localDayKey(now)
            val delivered = deliveredIds(prefs, today)
            val generation = prefs.getLong(KEY_SYNC_GENERATION, 0) + 1
            val nextIds = mutableSetOf<String>()
            for (raw in items) {
                val id = (raw["id"] as? Number)?.toInt() ?: continue
                val title = raw["title"] as? String ?: continue
                val trigger = (raw["triggerAtMs"] as? Number)?.toLong() ?: continue
                if (trigger <= now - 60_000L) continue
                val day = localDayKey(trigger)
                if (day == today && id.toString() in delivered) continue
                val target = maxOf(trigger, now + 15_000L)
                if (localDayKey(target) != day) continue
                val intent = Intent(context, ReminderReceiver::class.java).apply {
                    putExtra(EXTRA_ID, id)
                    putExtra(EXTRA_TITLE, title)
                    putExtra(EXTRA_BODY, raw["body"] as? String ?: "")
                    putExtra(EXTRA_SCHEDULED_DAY, day)
                    putExtra(EXTRA_SYNC_GENERATION, generation)
                }
                val pi = PendingIntent.getBroadcast(context, id, intent,
                    PendingIntent.FLAG_CANCEL_CURRENT or immutable)
                alarmManager.set(AlarmManager.RTC_WAKEUP, target, pi)
                nextIds.add(id.toString())
            }
            prefs.edit()
                .putStringSet(KEY_IDS, nextIds)
                .putLong(KEY_SYNC_GENERATION, generation)
                .putString(KEY_DELIVERED_DAY, today)
                .putStringSet(KEY_DELIVERED_IDS, HashSet(delivered))
                .apply()
        }
    }
}
