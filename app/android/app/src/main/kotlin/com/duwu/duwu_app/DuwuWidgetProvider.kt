package com.duwu.duwu_app

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.text.SpannableString
import android.text.Spanned
import android.text.style.ForegroundColorSpan
import android.text.style.RelativeSizeSpan
import android.widget.RemoteViews

/** 4x2 日均 — minimalist daily-cost hero card with in-place privacy toggle. */
class DuwuWidgetProvider : AppWidgetProvider() {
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

            val dailyText = if (masked) "¥ •••" else DuwuWidgetStore.formatDaily(data.totalDailyCost)
            val dailyLabel = SpannableString("$dailyText /天").apply {
                val flags = Spanned.SPAN_EXCLUSIVE_EXCLUSIVE
                setSpan(RelativeSizeSpan(0.46f), dailyText.length, length, flags)
                setSpan(ForegroundColorSpan(palette.ink2), dailyText.length, length, flags)
            }
            val totalLine = if (masked) {
                "总资产 ¥ ••••• · ${data.inUseCount} 件"
            } else {
                "总资产 ${DuwuWidgetStore.formatMoney(data.totalActiveValue)} · ${data.inUseCount} 件"
            }

            val views = RemoteViews(context.packageName, R.layout.widget_duwu).apply {
                setInt(R.id.widget_root, "setBackgroundResource", palette.cardBgRes)
                setInt(R.id.widget_quick_add, "setBackgroundResource", palette.solidCircleRes)
                setInt(R.id.widget_quick_search, "setBackgroundResource", palette.subtleCircleRes)

                setInt(R.id.widget_boat_icon, "setColorFilter", palette.ink3)
                setInt(R.id.widget_eye_icon, "setColorFilter", palette.ink3)
                setImageViewResource(
                    R.id.widget_eye_icon,
                    if (masked) R.drawable.ic_duwu_eye_off else R.drawable.ic_duwu_eye,
                )
                setInt(R.id.widget_plus_icon, "setColorFilter", palette.btnFg)
                setInt(R.id.widget_search_icon, "setColorFilter", palette.ink2)

                setTextColor(R.id.widget_daily_label, palette.ink3)
                setTextColor(R.id.widget_daily_value, palette.ink)
                setTextColor(R.id.widget_total_line, palette.ink3)

                setTextViewText(R.id.widget_daily_value, dailyLabel)
                setTextViewText(R.id.widget_total_line, totalLine)
            }

            val piFlags = DuwuWidgetStore.pendingIntentFlags()

            // In-place privacy toggle on left area
            views.setOnClickPendingIntent(
                R.id.widget_daily_area,
                DuwuWidgetStore.broadcastPi(context, 7101, DuwuWidgetStore.ACTION_TOGGLE_PRIVACY),
            )

            // Quick Add (+) -> duwu://quick-add
            val addIntent = Intent(Intent.ACTION_VIEW, Uri.parse("duwu://quick-add"), context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
            views.setOnClickPendingIntent(
                R.id.widget_quick_add,
                PendingIntent.getActivity(context, 7002, addIntent, piFlags),
            )

            // Quick Search -> duwu://search
            val searchIntent = Intent(Intent.ACTION_VIEW, Uri.parse("duwu://search"), context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
            views.setOnClickPendingIntent(
                R.id.widget_quick_search,
                PendingIntent.getActivity(context, 7003, searchIntent, piFlags),
            )

            appWidgetManager.updateAppWidget(appWidgetId, views)
        }
    }
}
