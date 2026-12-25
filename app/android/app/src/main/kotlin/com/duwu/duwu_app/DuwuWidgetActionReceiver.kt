package com.duwu.duwu_app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/** Handles zero-launch in-place widget interactions and midnight daily-cost recomputation. */
class DuwuWidgetActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        when (intent?.action) {
            DuwuWidgetStore.ACTION_TOGGLE_PRIVACY -> {
                DuwuWidgetStore.togglePrivacy(context)
                DuwuWidgetStore.refreshAllWidgets(context)
            }
            DuwuWidgetStore.ACTION_NEXT_ITEM -> {
                val count = DuwuWidgetStore.loadSnapshot(context).items.size
                DuwuWidgetStore.stepItemIndex(context, count)
                DuwuWidgetStore.refreshAllWidgets(context)
            }
            DuwuWidgetStore.ACTION_NEXT_WISH -> {
                val count = DuwuWidgetStore.loadSnapshot(context).wishes.size
                DuwuWidgetStore.stepWishIndex(context, count)
                DuwuWidgetStore.refreshAllWidgets(context)
            }
            DuwuWidgetStore.ACTION_MIDNIGHT_REFRESH -> {
                DuwuWidgetStore.refreshAllWidgets(context)
                DuwuWidgetStore.scheduleMidnightRefresh(context)
            }
        }
    }
}
