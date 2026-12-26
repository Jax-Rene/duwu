package com.duwu.duwu_app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.widget.Toast

/** Handles zero-launch in-place widget interactions and midnight daily-cost recomputation. */
class DuwuWidgetActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        val action = intent?.action ?: return
        if (action != DuwuWidgetStore.ACTION_TOGGLE_PRIVACY &&
            action != DuwuWidgetStore.ACTION_NEXT_ITEM &&
            action != DuwuWidgetStore.ACTION_NEXT_WISH &&
            action != DuwuWidgetStore.ACTION_MIDNIGHT_REFRESH
        ) {
            return
        }
        val appContext = context.applicationContext ?: context
        val pendingResult = goAsync()
        val submitted = DuwuWidgetStore.enqueue {
            try {
                handleAction(appContext, action)
            } finally {
                pendingResult?.finish()
            }
        }
        if (!submitted) {
            pendingResult?.finish()
            if (action == DuwuWidgetStore.ACTION_TOGGLE_PRIVACY) {
                showPrivacySaveFailedToast(appContext)
            }
        }
    }

    private fun handleAction(context: Context, action: String) {
        when (action) {
            DuwuWidgetStore.ACTION_TOGGLE_PRIVACY -> {
                val masked = runCatching { DuwuWidgetStore.togglePrivacy(context) }.getOrNull()
                if (masked != null && runCatching { DuwuWidgetStore.refreshAllWidgets(context) }.isSuccess) {
                    DuwuWidgetStore.notifyPrivacyChanged(masked)
                } else {
                    showPrivacySaveFailedToast(context)
                }
            }
            DuwuWidgetStore.ACTION_NEXT_ITEM -> {
                runCatching {
                    val count = DuwuWidgetStore.loadSnapshot(context).items.size
                    DuwuWidgetStore.stepItemIndex(context, count)
                    DuwuWidgetStore.refreshAllWidgets(context)
                }
            }
            DuwuWidgetStore.ACTION_NEXT_WISH -> {
                runCatching {
                    val count = DuwuWidgetStore.loadSnapshot(context).wishes.size
                    DuwuWidgetStore.stepWishIndex(context, count)
                    DuwuWidgetStore.refreshAllWidgets(context)
                }
            }
            DuwuWidgetStore.ACTION_MIDNIGHT_REFRESH -> {
                runCatching {
                    DuwuWidgetStore.refreshAllWidgets(context)
                    DuwuWidgetStore.scheduleMidnightRefresh(context)
                }
            }
        }
    }

    private fun showPrivacySaveFailedToast(context: Context) {
        val message = "未能确认隐私设置，请核对桌面上的金额是否已遮挡"
        DuwuWidgetStore.postToMainThread {
            runCatching {
                Toast.makeText(context, message, Toast.LENGTH_LONG).show()
            }
        }
    }
}
