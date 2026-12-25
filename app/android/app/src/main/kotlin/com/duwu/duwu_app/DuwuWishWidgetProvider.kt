package com.duwu.duwu_app

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.view.View
import android.widget.RemoteViews
import kotlin.math.max
import kotlin.math.min

/** 4x2 心愿 — minimalist cooling-off progress widget with in-place wish cycling. */
class DuwuWishWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        DuwuWidgetStore.scheduleMidnightRefresh(context)
        for (id in appWidgetIds) {
            updateSingle(context, appWidgetManager, id)
        }
    }

    companion object {
        fun updateSingle(
            context: Context,
            appWidgetManager: AppWidgetManager,
            appWidgetId: Int,
        ) {
            val palette = DuwuWidgetStore.resolvePalette(context)
            val data = DuwuWidgetStore.loadSnapshot(context)
            val masked = DuwuWidgetStore.isPrivacyMasked(context)
            val wishes = data.wishes

            val views = RemoteViews(context.packageName, R.layout.widget_duwu_wish).apply {
                setInt(R.id.widget_wish_root, "setBackgroundResource", palette.cardBgRes)
                setInt(R.id.widget_wish_refresh, "setBackgroundResource", palette.subtleCircleRes)
                setInt(R.id.widget_wish_refresh_icon, "setColorFilter", palette.ink2)
                setTextColor(R.id.widget_wish_name, palette.ink)
                setTextColor(R.id.widget_wish_sub, palette.ink3)
            }

            val piFlags = DuwuWidgetStore.pendingIntentFlags()

            views.setOnClickPendingIntent(
                R.id.widget_wish_refresh,
                DuwuWidgetStore.broadcastPi(context, 7103, DuwuWidgetStore.ACTION_NEXT_WISH),
            )

            if (wishes.isEmpty()) {
                views.setTextViewText(R.id.widget_wish_name, "心愿单已清空")
                val subText = if (data.resistedCount > 0) {
                    val savedTxt = if (masked) "¥ ••••" else DuwuWidgetStore.formatMoneyInt(data.savedAmount)
                    "已克制 ${data.resistedCount} 次 · 省下 $savedTxt"
                } else {
                    "冷静期提醒 · 点此打开心愿单"
                }
                views.setTextViewText(R.id.widget_wish_sub, subText)
                views.setViewVisibility(R.id.widget_wish_progress_row, View.GONE)
                views.setImageViewResource(R.id.widget_wish_image, R.drawable.ic_duwu_wish_placeholder)
                views.setInt(R.id.widget_wish_image, "setColorFilter", palette.ink3)
            } else {
                val idx = DuwuWidgetStore.getWishIndex(context) % wishes.size
                val wish = wishes[idx]
                val waited = DuwuWidgetStore.daysSince(wish.createdDate)
                val cool = max(1, wish.coolDays)
                val ready = waited >= cool
                val remain = max(0, cool - waited)
                val pct = min(100, ((waited.toFloat() / cool.toFloat()) * 100f).toInt())

                val subText = if (masked) {
                    "¥ •••• · 约 ¥ ••/天"
                } else {
                    "${DuwuWidgetStore.formatMoneyInt(wish.price)} · 约 ${DuwuWidgetStore.formatDaily(wish.price / 365.0)}/天"
                }

                views.setTextViewText(R.id.widget_wish_name, wish.name)
                views.setTextViewText(R.id.widget_wish_sub, subText)
                views.setViewVisibility(R.id.widget_wish_progress_row, View.VISIBLE)

                if (ready) {
                    views.setViewVisibility(R.id.widget_wish_progress_ochre, View.GONE)
                    views.setViewVisibility(R.id.widget_wish_progress_sage, View.VISIBLE)
                    views.setProgressBar(R.id.widget_wish_progress_sage, 100, 100, false)
                    views.setTextViewText(R.id.widget_wish_status, "冷静期满")
                    views.setTextColor(R.id.widget_wish_status, palette.sage)
                } else {
                    views.setViewVisibility(R.id.widget_wish_progress_sage, View.GONE)
                    views.setViewVisibility(R.id.widget_wish_progress_ochre, View.VISIBLE)
                    views.setProgressBar(R.id.widget_wish_progress_ochre, 100, pct, false)
                    views.setTextViewText(R.id.widget_wish_status, "剩 $remain 天")
                    views.setTextColor(R.id.widget_wish_status, palette.ink2)
                }

                val bmp = DuwuWidgetStore.loadRoundedThumbnail(context, wish.imageKey, 144, 18f)
                if (bmp != null) {
                    views.setInt(R.id.widget_wish_image, "setColorFilter", 0)
                    views.setImageViewBitmap(R.id.widget_wish_image, bmp)
                } else {
                    views.setImageViewResource(R.id.widget_wish_image, R.drawable.ic_duwu_wish_placeholder)
                    views.setInt(R.id.widget_wish_image, "setColorFilter", palette.ink3)
                }
            }

            val wishIntent = Intent(Intent.ACTION_VIEW, Uri.parse("duwu://wish"), context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
            views.setOnClickPendingIntent(
                R.id.widget_wish_root,
                PendingIntent.getActivity(context, 7021, wishIntent, piFlags),
            )

            appWidgetManager.updateAppWidget(appWidgetId, views)
        }
    }
}
