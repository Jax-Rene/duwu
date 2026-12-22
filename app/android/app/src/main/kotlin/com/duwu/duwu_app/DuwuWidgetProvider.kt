package com.duwu.duwu_app

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.widget.RemoteViews

class DuwuWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        for (appWidgetId in appWidgetIds) {
            updateSingleWidget(context, appWidgetManager, appWidgetId)
        }
    }

    companion object {
        private const val PREFS_NAME = "duwu_widget_prefs"
        private const val KEY_TOTAL = "totalValue"
        private const val KEY_DAILY = "dailyCost"
        private const val KEY_SUB = "subtitle"
        private const val KEY_WISH = "wishSummary"

        fun saveAndRefreshAll(
            context: Context,
            totalValue: String,
            dailyCost: String,
            subtitle: String,
            wishSummary: String
        ) {
            context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putString(KEY_TOTAL, totalValue)
                .putString(KEY_DAILY, dailyCost)
                .putString(KEY_SUB, subtitle)
                .putString(KEY_WISH, wishSummary)
                .apply()

            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(ComponentName(context, DuwuWidgetProvider::class.java))
            for (id in ids) {
                updateSingleWidget(context, manager, id)
            }
        }

        private fun updateSingleWidget(
            context: Context,
            appWidgetManager: AppWidgetManager,
            appWidgetId: Int
        ) {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val total = prefs.getString(KEY_TOTAL, "¥0") ?: "¥0"
            val daily = prefs.getString(KEY_DAILY, "¥0.0/天") ?: "¥0.0/天"
            val sub = prefs.getString(KEY_SUB, "在役 0 件") ?: "在役 0 件"
            val wish = prefs.getString(KEY_WISH, "打开渡物查看资产") ?: "打开渡物查看资产"

            val views = RemoteViews(context.packageName, R.layout.widget_duwu).apply {
                setTextViewText(R.id.widget_total_value, total)
                setTextViewText(R.id.widget_daily_cost, "日均 $daily")
                setTextViewText(R.id.widget_subtitle, sub)
                setTextViewText(R.id.widget_wish_summary, wish)
            }

            val piFlags = PendingIntent.FLAG_UPDATE_CURRENT or
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0

            val launchIntent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
            val launchPi = PendingIntent.getActivity(context, 7001, launchIntent, piFlags)
            views.setOnClickPendingIntent(R.id.widget_root, launchPi)

            val quickAddIntent = Intent(Intent.ACTION_VIEW, Uri.parse("duwu://quick-add"), context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
            val quickAddPi = PendingIntent.getActivity(context, 7002, quickAddIntent, piFlags)
            views.setOnClickPendingIntent(R.id.widget_quick_add, quickAddPi)

            appWidgetManager.updateAppWidget(appWidgetId, views)
        }
    }
}
