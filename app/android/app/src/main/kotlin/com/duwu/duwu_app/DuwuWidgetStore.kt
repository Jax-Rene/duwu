package com.duwu.duwu_app

import android.app.AlarmManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Shader
import android.os.Build
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.text.NumberFormat
import java.util.Calendar
import java.util.Locale
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

data class WidgetPalette(
    val cardBgRes: Int,
    val solidCircleRes: Int,
    val subtleCircleRes: Int,
    val ink: Int,
    val ink2: Int,
    val ink3: Int,
    val btnFg: Int,
    val sage: Int,
    val ochre: Int,
)

data class WidgetItemEntry(
    val id: String,
    val name: String,
    val netCost: Double,
    val purchaseDate: String,
    val imageKey: String,
)

data class WidgetWishEntry(
    val id: String,
    val name: String,
    val price: Double,
    val createdDate: String,
    val coolDays: Int,
    val imageKey: String,
)

data class WidgetSnapshotData(
    val totalActiveValue: Double,
    val inUseCount: Int,
    val totalDailyCost: Double,
    val savedAmount: Double,
    val resistedCount: Int,
    val items: List<WidgetItemEntry>,
    val wishes: List<WidgetWishEntry>,
)

object DuwuWidgetStore {
    const val PREFS_NAME = "duwu_widget_prefs"
    private const val KEY_PAYLOAD = "payload_json"
    private const val KEY_THEME = "widget_theme"
    private const val KEY_PRIVACY = "widget_privacy"
    private const val KEY_ITEM_IDX = "widget_item_index"
    private const val KEY_WISH_IDX = "widget_wish_index"
    private const val REQ_MIDNIGHT = 7199

    const val ACTION_TOGGLE_PRIVACY = "com.duwu.duwu_app.WIDGET_TOGGLE_PRIVACY"
    const val ACTION_NEXT_ITEM = "com.duwu.duwu_app.WIDGET_NEXT_ITEM"
    const val ACTION_NEXT_WISH = "com.duwu.duwu_app.WIDGET_NEXT_WISH"
    const val ACTION_MIDNIGHT_REFRESH = "com.duwu.duwu_app.WIDGET_MIDNIGHT_REFRESH"

    fun thumbsDir(context: Context): File =
        File(context.filesDir, "widget_thumbs").apply { mkdirs() }

    fun getTheme(context: Context): String =
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .getString(KEY_THEME, "auto") ?: "auto"

    fun isPrivacyMasked(context: Context): Boolean =
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .getBoolean(KEY_PRIVACY, false)

    fun setPrivacyMasked(context: Context, masked: Boolean) {
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putBoolean(KEY_PRIVACY, masked)
            .apply()
    }

    fun togglePrivacy(context: Context) {
        setPrivacyMasked(context, !isPrivacyMasked(context))
    }

    fun getItemIndex(context: Context): Int =
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .getInt(KEY_ITEM_IDX, 0)

    fun stepItemIndex(context: Context, count: Int) {
        if (count <= 0) return
        val next = (getItemIndex(context) + 1) % count
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putInt(KEY_ITEM_IDX, next)
            .apply()
    }

    fun getWishIndex(context: Context): Int =
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .getInt(KEY_WISH_IDX, 0)

    fun stepWishIndex(context: Context, count: Int) {
        if (count <= 0) return
        val next = (getWishIndex(context) + 1) % count
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putInt(KEY_WISH_IDX, next)
            .apply()
    }

    fun saveSyncPayload(
        context: Context,
        payloadJson: String,
        theme: String?,
        privacy: Boolean?,
        syncPrivacy: Boolean,
    ) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val editor = prefs.edit().putString(KEY_PAYLOAD, payloadJson)
        if (!theme.isNullOrBlank()) {
            editor.putString(KEY_THEME, theme)
        }
        if (syncPrivacy && privacy != null) {
            editor.putBoolean(KEY_PRIVACY, privacy)
        }
        editor.apply()
        scheduleMidnightRefresh(context)
    }

    fun resolvePalette(context: Context): WidgetPalette {
        val nightMode = context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK
        val systemDark = nightMode == Configuration.UI_MODE_NIGHT_YES
        val theme = getTheme(context)
        val isDark = when (theme) {
            "dark" -> true
            "light" -> false
            else -> systemDark
        }
        val isFrost = theme == "frost"

        return if (isDark) {
            WidgetPalette(
                cardBgRes = if (isFrost) R.drawable.widget_bg_frost_dark else R.drawable.widget_bg_dark,
                solidCircleRes = R.drawable.widget_circle_solid_dark,
                subtleCircleRes = R.drawable.widget_circle_subtle_dark,
                ink = Color.parseColor("#F2EFE9"),
                ink2 = Color.parseColor("#A6A096"),
                ink3 = Color.parseColor("#7A756D"),
                btnFg = Color.parseColor("#141412"),
                sage = Color.parseColor("#67A882"),
                ochre = Color.parseColor("#D99552"),
            )
        } else {
            WidgetPalette(
                cardBgRes = if (isFrost) R.drawable.widget_bg_frost_light else R.drawable.widget_bg_light,
                solidCircleRes = R.drawable.widget_circle_solid_light,
                subtleCircleRes = R.drawable.widget_circle_subtle_light,
                ink = Color.parseColor("#1B1A17"),
                ink2 = Color.parseColor("#6B655D"),
                ink3 = Color.parseColor("#969087"),
                btnFg = Color.parseColor("#FAF8F4"),
                sage = Color.parseColor("#386B4E"),
                ochre = Color.parseColor("#B56928"),
            )
        }
    }

    fun loadSnapshot(context: Context): WidgetSnapshotData {
        val raw = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .getString(KEY_PAYLOAD, null)
        if (raw.isNullOrBlank()) {
            return WidgetSnapshotData(0.0, 0, 0.0, 0.0, 0, emptyList(), emptyList())
        }
        return try {
            val obj = JSONObject(raw)
            val totalValue = obj.optDouble("totalActiveValue", 0.0)
            val inUseCount = obj.optInt("inUseCount", 0)
            val savedAmount = obj.optDouble("savedAmount", 0.0)
            val resistedCount = obj.optInt("resistedCount", 0)

            var dailySum = 0.0
            val calcArr = obj.optJSONArray("inUseCalc")
            if (calcArr != null && calcArr.length() > 0) {
                for (i in 0 until calcArr.length()) {
                    val row = calcArr.optJSONObject(i) ?: continue
                    val net = max(0.0, row.optDouble("netCost", 0.0))
                    val pDate = row.optString("purchaseDate", "")
                    dailySum += net / daysSince(pDate)
                }
            } else {
                dailySum = obj.optDouble("fallbackDailyCost", 0.0)
            }

            val items = parseItems(obj.optJSONArray("items"))
            val wishes = parseWishes(obj.optJSONArray("wishes"))
            WidgetSnapshotData(
                totalActiveValue = totalValue,
                inUseCount = inUseCount,
                totalDailyCost = dailySum,
                savedAmount = savedAmount,
                resistedCount = resistedCount,
                items = items,
                wishes = wishes,
            )
        } catch (_: Exception) {
            WidgetSnapshotData(0.0, 0, 0.0, 0.0, 0, emptyList(), emptyList())
        }
    }

    private fun parseItems(arr: JSONArray?): List<WidgetItemEntry> {
        if (arr == null) return emptyList()
        val list = ArrayList<WidgetItemEntry>(arr.length())
        for (i in 0 until arr.length()) {
            val o = arr.optJSONObject(i) ?: continue
            val id = o.optString("id", "")
            if (id.isEmpty()) continue
            list.add(
                WidgetItemEntry(
                    id = id,
                    name = o.optString("name", "未命名物品"),
                    netCost = max(0.0, o.optDouble("netCost", 0.0)),
                    purchaseDate = o.optString("purchaseDate", ""),
                    imageKey = o.optString("imageKey", ""),
                )
            )
        }
        return list
    }

    private fun parseWishes(arr: JSONArray?): List<WidgetWishEntry> {
        if (arr == null) return emptyList()
        val list = ArrayList<WidgetWishEntry>(arr.length())
        for (i in 0 until arr.length()) {
            val o = arr.optJSONObject(i) ?: continue
            val id = o.optString("id", "")
            if (id.isEmpty()) continue
            list.add(
                WidgetWishEntry(
                    id = id,
                    name = o.optString("name", "未命名心愿"),
                    price = max(0.0, o.optDouble("price", 0.0)),
                    createdDate = o.optString("createdDate", ""),
                    coolDays = max(1, o.optInt("coolDays", 14)),
                    imageKey = o.optString("imageKey", ""),
                )
            )
        }
        return list
    }

    /** API 21+ safe date difference (always >= 1 day). */
    fun daysSince(isoDate: String): Int {
        val parts = isoDate.trim().take(10).split("-")
        if (parts.size != 3) return 1
        val y = parts[0].toIntOrNull() ?: return 1
        val m = parts[1].toIntOrNull() ?: return 1
        val d = parts[2].toIntOrNull() ?: return 1

        val start = Calendar.getInstance().apply {
            clear()
            set(y, m - 1, d, 12, 0, 0)
        }
        val today = Calendar.getInstance().apply {
            val ty = get(Calendar.YEAR)
            val tm = get(Calendar.MONTH)
            val td = get(Calendar.DAY_OF_MONTH)
            clear()
            set(ty, tm, td, 12, 0, 0)
        }
        val diff = ((today.timeInMillis - start.timeInMillis) / 86_400_000L).toInt()
        return max(1, diff)
    }

    fun formatMoneyInt(amount: Double): String {
        val fmt = NumberFormat.getIntegerInstance(Locale.US)
        return "¥${fmt.format(amount.roundToInt())}"
    }

    fun formatDaily(amount: Double): String {
        return String.format(Locale.US, "¥%.1f", max(0.0, amount))
    }

    fun loadRoundedThumbnail(
        context: Context,
        imageKey: String,
        targetSizePx: Int = 156,
        cornerRadiusPx: Float = 20f,
    ): Bitmap? {
        if (imageKey.isBlank()) return null
        val file = File(thumbsDir(context), "$imageKey.img")
        if (!file.exists() || file.length() <= 0L) return null
        return try {
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(file.absolutePath, bounds)
            if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null

            var sample = 1
            while (max(bounds.outWidth / sample, bounds.outHeight / sample) > targetSizePx * 2) {
                sample *= 2
            }
            val decodeOpts = BitmapFactory.Options().apply {
                inSampleSize = sample
                inPreferredConfig = Bitmap.Config.ARGB_8888
            }
            val src = BitmapFactory.decodeFile(file.absolutePath, decodeOpts) ?: return null

            val out = Bitmap.createBitmap(targetSizePx, targetSizePx, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(out)
            val scale = min(
                targetSizePx.toFloat() / src.width.toFloat(),
                targetSizePx.toFloat() / src.height.toFloat(),
            )
            val scaledW = src.width * scale
            val scaledH = src.height * scale
            val dx = (targetSizePx - scaledW) / 2f
            val dy = (targetSizePx - scaledH) / 2f

            val shader = BitmapShader(src, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP)
            val matrix = Matrix().apply {
                setScale(scale, scale)
                postTranslate(dx, dy)
            }
            shader.setLocalMatrix(matrix)

            val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { this.shader = shader }
            val rect = RectF(dx, dy, dx + scaledW, dy + scaledH)
            val r = min(cornerRadiusPx, min(scaledW, scaledH) * 0.22f)
            canvas.drawRoundRect(rect, r, r, paint)
            if (src != out) src.recycle()
            out
        } catch (_: Exception) {
            null
        }
    }

    fun pendingIntentFlags(): Int =
        PendingIntent.FLAG_UPDATE_CURRENT or
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0

    fun broadcastPi(context: Context, requestCode: Int, action: String): PendingIntent {
        val intent = Intent(context, DuwuWidgetActionReceiver::class.java).apply {
            this.action = action
        }
        return PendingIntent.getBroadcast(context, requestCode, intent, pendingIntentFlags())
    }

    fun scheduleMidnightRefresh(context: Context) {
        val alarm = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val next = Calendar.getInstance().apply {
            add(Calendar.DAY_OF_YEAR, 1)
            set(Calendar.HOUR_OF_DAY, 0)
            set(Calendar.MINUTE, 2)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }
        val pi = broadcastPi(context, REQ_MIDNIGHT, ACTION_MIDNIGHT_REFRESH)
        alarm.cancel(pi)
        alarm.set(AlarmManager.RTC, next.timeInMillis, pi)
    }

    fun refreshAllWidgets(context: Context) {
        val manager = AppWidgetManager.getInstance(context)
        val dailyIds = manager.getAppWidgetIds(ComponentName(context, DuwuWidgetProvider::class.java))
        for (id in dailyIds) {
            DuwuWidgetProvider.updateSingle(context, manager, id)
        }
        val slIds = manager.getAppWidgetIds(ComponentName(context, DuwuStillLifeWidgetProvider::class.java))
        for (id in slIds) {
            DuwuStillLifeWidgetProvider.updateSingle(context, manager, id)
        }
        val wishIds = manager.getAppWidgetIds(ComponentName(context, DuwuWishWidgetProvider::class.java))
        for (id in wishIds) {
            DuwuWishWidgetProvider.updateSingle(context, manager, id)
        }
    }

    fun canPinWidgets(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        val manager = AppWidgetManager.getInstance(context)
        return manager.isRequestPinAppWidgetSupported
    }

    fun requestPinWidget(context: Context, kind: String): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        val manager = AppWidgetManager.getInstance(context)
        if (!manager.isRequestPinAppWidgetSupported) return false
        val cls = when (kind) {
            "still_life" -> DuwuStillLifeWidgetProvider::class.java
            "wish" -> DuwuWishWidgetProvider::class.java
            else -> DuwuWidgetProvider::class.java
        }
        val provider = ComponentName(context, cls)
        return try {
            manager.requestPinAppWidget(provider, null, null)
        } catch (_: Exception) {
            false
        }
    }
}
