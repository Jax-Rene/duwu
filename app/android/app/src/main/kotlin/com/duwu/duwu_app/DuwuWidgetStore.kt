package com.duwu.duwu_app

import android.app.AlarmManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.SharedPreferences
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
import android.os.Handler
import android.os.Looper
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.lang.ref.WeakReference
import java.math.BigDecimal
import java.math.RoundingMode
import java.util.Calendar
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicReference
import kotlin.math.max
import kotlin.math.min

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
    private const val KEY_PRIVACY_COMMIT_NONCE = "widget_privacy_commit_nonce"
    private const val KEY_ITEM_IDX = "widget_item_index"
    private const val KEY_WISH_IDX = "widget_wish_index"
    private const val REQ_MIDNIGHT = 7199

    const val ACTION_TOGGLE_PRIVACY = "com.duwu.duwu_app.WIDGET_TOGGLE_PRIVACY"
    const val ACTION_NEXT_ITEM = "com.duwu.duwu_app.WIDGET_NEXT_ITEM"
    const val ACTION_NEXT_WISH = "com.duwu.duwu_app.WIDGET_NEXT_WISH"
    const val ACTION_MIDNIGHT_REFRESH = "com.duwu.duwu_app.WIDGET_MIDNIGHT_REFRESH"

    // Single process-wide sequential executor so Activity and BroadcastReceiver
    // state reads, writes, and widget refreshes run off the main thread in arrival order.
    private val widgetExecutor = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "duwu-widget-io").apply { isDaemon = true }
    }
    private val mainHandler by lazy { Handler(Looper.getMainLooper()) }
    private val privacyListenerRef = AtomicReference<WeakReference<(Boolean) -> Unit>?>(null)

    @Volatile
    private var privacyPersistenceUnconfirmed: Boolean = false

    @Volatile
    private var effectivePrivacyOverride: Boolean? = null

    fun enqueue(task: () -> Unit): Boolean = try {
        widgetExecutor.execute(task)
        true
    } catch (_: Exception) {
        false
    }

    fun postToMainThread(task: () -> Unit) {
        mainHandler.post(task)
    }

    fun thumbsDir(context: Context): File =
        File(context.filesDir, "widget_thumbs").apply { mkdirs() }

    fun getTheme(context: Context): String =
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .getString(KEY_THEME, "auto") ?: "auto"

    fun isPrivacyMasked(context: Context): Boolean {
        effectivePrivacyOverride?.let { return it }
        return context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .getBoolean(KEY_PRIVACY, false)
    }

    @Volatile
    private var refreshPending = false

    private fun commitPrivacyState(
        context: Context,
        masked: Boolean,
        pending: SharedPreferences.Editor? = null,
    ): Boolean = try {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val editor = pending ?: prefs.edit()
        if (pending == null || privacyPersistenceUnconfirmed) {
            // A failed commit can still change the in-memory map. Force an actual
            // change on rollback/retry, even when 'masked' is already in that map.
            val revision = prefs.getLong(KEY_PRIVACY_COMMIT_NONCE, 0L)
            editor.putLong(KEY_PRIVACY_COMMIT_NONCE, revision + 1L)
        }
        editor.putBoolean(KEY_PRIVACY, masked).commit()
    } catch (_: Exception) {
        false
    }

    // This runs on the same serial queue as widget toggles. Retry a failed
    // rollback before trusting the in-memory preferences again.
    private fun resolveConfirmedPrivacy(context: Context): Boolean? {
        val previous = effectivePrivacyOverride
        if (privacyPersistenceUnconfirmed && previous != null &&
            !commitPrivacyState(context, previous)
        ) return null
        val current = try {
            isPrivacyMasked(context)
        } catch (_: Exception) {
            privacyPersistenceUnconfirmed = true
            return null
        }
        if (privacyPersistenceUnconfirmed) {
            effectivePrivacyOverride = null
            privacyPersistenceUnconfirmed = false
            refreshPending = true
        }
        return current
    }

    fun readWidgetState(context: Context): Map<String, Any> {
        val confirmedPrivacy = resolveConfirmedPrivacy(context)
        if (confirmedPrivacy != null && refreshPending) {
            runCatching { refreshAllWidgets(context) }
        }
        val state = LinkedHashMap<String, Any>(4)
        state["thumbsDir"] = runCatching { thumbsDir(context).absolutePath }.getOrDefault("")
        state["theme"] = runCatching { getTheme(context) }.getOrDefault("auto")
        state["canPin"] = runCatching { canPinWidgets(context) }.getOrDefault(false)
        // Omit privacy when disk persistence or desktop refresh is still unconfirmed
        // so Flutter keeps thumbnail sync working without misreporting privacy state.
        if (confirmedPrivacy != null && !refreshPending) {
            state["privacy"] = confirmedPrivacy
        }
        return state
    }

    fun registerPrivacyChangedListener(listener: (Boolean) -> Unit) {
        privacyListenerRef.set(WeakReference(listener))
    }

    fun unregisterPrivacyChangedListener(listener: (Boolean) -> Unit) {
        while (true) {
            val current = privacyListenerRef.get() ?: return
            val referent = current.get()
            // Never clear a newer Activity's listener; only clear our own or a GC'd ref.
            if (referent !== listener && referent != null) return
            if (privacyListenerRef.compareAndSet(current, null)) return
        }
    }

    fun notifyPrivacyChanged(masked: Boolean) {
        val current = privacyListenerRef.get() ?: return
        val listener = current.get()
        if (listener == null) {
            privacyListenerRef.compareAndSet(current, null)
            return
        }
        runCatching { listener.invoke(masked) }
    }

    private fun recoverPrivacyAfterCommitFailure(context: Context, previousMasked: Boolean?) {
        if (previousMasked == null) {
            privacyPersistenceUnconfirmed = true
            return
        }
        // Best-effort rollback so SharedPreferences' mutated in-memory map does not
        // retain the failed value and get flushed to disk by a later unrelated apply().
        val rolledBack = commitPrivacyState(context, previousMasked)
        if (rolledBack) {
            effectivePrivacyOverride = null
            privacyPersistenceUnconfirmed = false
        } else {
            effectivePrivacyOverride = previousMasked
            privacyPersistenceUnconfirmed = true
        }
    }

    private fun persistPrivacyMasked(
        context: Context,
        previous: Boolean,
        target: Boolean,
        editor: SharedPreferences.Editor,
    ): Boolean {
        // Hold the previous visible state while commit() is in flight so concurrent
        // widget updates never drop an active mask or imply privacy before disk confirms.
        effectivePrivacyOverride = previous
        if (commitPrivacyState(context, target, editor)) {
            effectivePrivacyOverride = null
            privacyPersistenceUnconfirmed = false
            return true
        }
        recoverPrivacyAfterCommitFailure(context, previous)
        return false
    }

    /** Toggles and confirms privacy persistence; returns the new state or null on failure. */
    fun togglePrivacy(context: Context): Boolean? {
        val previous = try {
            isPrivacyMasked(context)
        } catch (_: Exception) {
            recoverPrivacyAfterCommitFailure(context, null)
            return null
        }
        val next = !previous
        val editor = try {
            context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE).edit()
        } catch (_: Exception) {
            return null
        }
        return if (persistPrivacyMasked(context, previous, next, editor)) next else null
    }

    fun getItemIndex(context: Context): Int =
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .getInt(KEY_ITEM_IDX, 0)

    fun stepItemIndex(context: Context, count: Int) {
        if (count <= 0) return
        val next = (getItemIndex(context) + 1) % count
        val editor = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putInt(KEY_ITEM_IDX, next)
        effectivePrivacyOverride?.let { editor.putBoolean(KEY_PRIVACY, it) }
        editor.apply()
    }

    fun getWishIndex(context: Context): Int =
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .getInt(KEY_WISH_IDX, 0)

    fun stepWishIndex(context: Context, count: Int) {
        if (count <= 0) return
        val next = (getWishIndex(context) + 1) % count
        val editor = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putInt(KEY_WISH_IDX, next)
        effectivePrivacyOverride?.let { editor.putBoolean(KEY_PRIVACY, it) }
        editor.apply()
    }

    fun saveSyncPayload(
        context: Context,
        payloadJson: String,
        theme: String?,
        privacy: Boolean?,
        syncPrivacy: Boolean,
    ): Boolean {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val editor = prefs.edit().putString(KEY_PAYLOAD, payloadJson)
        if (!theme.isNullOrBlank()) editor.putString(KEY_THEME, theme)
        if (syncPrivacy) {
            if (privacy == null) return false
            val previous = try {
                isPrivacyMasked(context)
            } catch (_: Exception) {
                recoverPrivacyAfterCommitFailure(context, null)
                return false
            }
            if (!persistPrivacyMasked(context, previous, privacy, editor)) return false
        } else {
            // Ordinary refreshes must leave the widget's privacy preference alone;
            // keep an unconfirmed rollback override intact in memory without confirming it.
            effectivePrivacyOverride?.let { editor.putBoolean(KEY_PRIVACY, it) }
            editor.apply()
        }
        runCatching { scheduleMidnightRefresh(context) }
        return true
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

    fun formatMoney(amount: Double): String = formatDecimal(amount, decimals = null)

    fun formatDaily(amount: Double): String = formatDecimal(amount, decimals = 1)

    // Matches Dart formatMoney: ROUND_HALF_UP on the shortest decimal form
    // (BigDecimal.valueOf uses Double.toString), comma grouping, symmetric sign,
    // non-finite fallback to zero, and omitting .00 only in default mode.
    private fun formatDecimal(amount: Double, decimals: Int?): String {
        val safe = if (amount.isFinite()) amount else 0.0
        val places = (decimals ?: 2).coerceIn(0, 20)
        val rounded = BigDecimal.valueOf(safe).setScale(places, RoundingMode.HALF_UP)
        val neg = rounded.signum() < 0
        val plain = rounded.abs().toPlainString()
        val dotIdx = plain.indexOf('.')
        val intPart = if (dotIdx >= 0) plain.substring(0, dotIdx) else plain
        val fracPart = if (dotIdx >= 0) plain.substring(dotIdx + 1) else ""

        val grouped = StringBuilder(intPart.length + intPart.length / 3)
        for (i in intPart.indices) {
            val rev = intPart.length - i
            grouped.append(intPart[i])
            if (rev > 1 && rev % 3 == 1) grouped.append(',')
        }
        val showDec = fracPart.isNotEmpty() && (decimals != null || fracPart != "00")
        val decPart = if (showDec) ".$fracPart" else ""
        return "${if (neg) "-" else ""}¥$grouped$decPart"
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
        refreshPending = true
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
        refreshPending = false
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
