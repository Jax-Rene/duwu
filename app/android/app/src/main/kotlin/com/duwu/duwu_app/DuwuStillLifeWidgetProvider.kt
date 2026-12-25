package com.duwu.duwu_app

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.widget.RemoteViews

/** 2x2 静物 — minimalist single-object desktop ornament with in-place refresh. */
class DuwuStillLifeWidgetProvider : AppWidgetProvider() {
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
            val items = data.items

            val views = RemoteViews(context.packageName, R.layout.widget_duwu_still_life).apply {
                setInt(R.id.widget_sl_root, "setBackgroundResource", palette.cardBgRes)
                setInt(R.id.widget_sl_refresh, "setBackgroundResource", palette.subtleCircleRes)
                setInt(R.id.widget_sl_boat, "setColorFilter", palette.ink3)
                setInt(R.id.widget_sl_refresh_icon, "setColorFilter", palette.ink2)
                setTextColor(R.id.widget_sl_name, palette.ink)
                setTextColor(R.id.widget_sl_meta, palette.ink3)
            }

            val piFlags = DuwuWidgetStore.pendingIntentFlags()

            views.setOnClickPendingIntent(
                R.id.widget_sl_refresh,
                DuwuWidgetStore.broadcastPi(context, 7102, DuwuWidgetStore.ACTION_NEXT_ITEM),
            )

            if (items.isEmpty()) {
                views.setTextViewText(R.id.widget_sl_name, "暂无在役物品")
                views.setTextViewText(R.id.widget_sl_meta, "点此记一物")
                views.setImageViewResource(R.id.widget_sl_image, R.drawable.ic_duwu_placeholder)
                views.setInt(R.id.widget_sl_image, "setColorFilter", palette.ink3)

                val addIntent = Intent(Intent.ACTION_VIEW, Uri.parse("duwu://quick-add"), context, MainActivity::class.java).apply {
                    flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
                }
                views.setOnClickPendingIntent(
                    R.id.widget_sl_open,
                    PendingIntent.getActivity(context, 7011, addIntent, piFlags),
                )
            } else {
                val idx = DuwuWidgetStore.getItemIndex(context) % items.size
                val item = items[idx]
                val days = DuwuWidgetStore.daysSince(item.purchaseDate)
                val daily = item.netCost / days
                val meta = if (masked) "¥ ••/天 · ${days}天" else "${DuwuWidgetStore.formatDaily(daily)}/天 · ${days}天"

                views.setTextViewText(R.id.widget_sl_name, item.name)
                views.setTextViewText(R.id.widget_sl_meta, meta)

                val bmp = DuwuWidgetStore.loadRoundedThumbnail(context, item.imageKey, 156, 20f)
                if (bmp != null) {
                    views.setInt(R.id.widget_sl_image, "setColorFilter", 0)
                    views.setImageViewBitmap(R.id.widget_sl_image, bmp)
                } else {
                    views.setImageViewResource(R.id.widget_sl_image, R.drawable.ic_duwu_placeholder)
                    views.setInt(R.id.widget_sl_image, "setColorFilter", palette.ink3)
                }

                val itemUri = Uri.parse("duwu://item/${Uri.encode(item.id)}")
                val itemIntent = Intent(Intent.ACTION_VIEW, itemUri, context, MainActivity::class.java).apply {
                    flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
                }
                views.setOnClickPendingIntent(
                    R.id.widget_sl_open,
                    PendingIntent.getActivity(context, 7012, itemIntent, piFlags),
                )
            }

            appWidgetManager.updateAppWidget(appWidgetId, views)
        }
    }
}
