package com.telesia.app

import android.content.ComponentName
import android.content.Context
import android.provider.Settings
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import org.json.JSONArray
import org.json.JSONObject

/** Keeps the latest notifications (on the phone only) so Telesia can answer "what did I miss?". */
class NotifListener : NotificationListenerService() {
    companion object {
        private val recent = ArrayDeque<JSONObject>()
        private const val MAX = 150

        fun enabled(ctx: Context): Boolean {
            val flat = Settings.Secure.getString(ctx.contentResolver, "enabled_notification_listeners") ?: return false
            return flat.contains(ComponentName(ctx, NotifListener::class.java).flattenToString()) || flat.contains(ctx.packageName + "/")
        }

        @Synchronized fun list(ctx: Context, limit: Int, query: String, app: String): String {
            val out = JSONArray()
            val q = query.lowercase()
            val a = app.lowercase()
            for (o in recent.reversed()) {
                if (out.length() >= limit) break
                val text = (o.optString("title") + " " + o.optString("text")).lowercase()
                if (q.isNotEmpty() && !text.contains(q)) continue
                if (a.isNotEmpty() && !o.optString("app").lowercase().contains(a) && !o.optString("pkg").lowercase().contains(a)) continue
                out.put(o)
            }
            return out.toString()
        }

        @Synchronized private fun add(o: JSONObject) {
            // Replace an update of the same notification instead of keeping both.
            recent.removeAll { it.optString("key") == o.optString("key") && it.optString("text") == o.optString("text") }
            recent.addLast(o)
            while (recent.size > MAX) recent.removeFirst()
        }
    }

    override fun onNotificationPosted(sbn: StatusBarNotification) {
        try {
            if (sbn.packageName == packageName) return
            val n = sbn.notification ?: return
            if ((n.flags and android.app.Notification.FLAG_ONGOING_EVENT) != 0) return
            val ex = n.extras
            val title = ex.getCharSequence(android.app.Notification.EXTRA_TITLE)?.toString() ?: ""
            val text = (ex.getCharSequence(android.app.Notification.EXTRA_BIG_TEXT)
                ?: ex.getCharSequence(android.app.Notification.EXTRA_TEXT))?.toString() ?: ""
            if (title.isBlank() && text.isBlank()) return
            val label = try {
                packageManager.getApplicationLabel(packageManager.getApplicationInfo(sbn.packageName, 0)).toString()
            } catch (_: Exception) { sbn.packageName }
            add(JSONObject().apply {
                put("key", sbn.key)
                put("pkg", sbn.packageName)
                put("app", label)
                put("title", title.take(200))
                put("text", text.take(600))
                put("time", sbn.postTime)
            })
            // WhatsApp: kept per chat in Telesia's phone-only store, so it can answer "what did I miss?".
            if (WhatsApp.isWa(sbn.packageName) && WhatsApp.capturing(this)) {
                try { WhatsApp.capture(this, sbn) } catch (_: Throwable) {}
            }
        } catch (_: Throwable) {}
    }

    override fun onNotificationRemoved(sbn: StatusBarNotification) {
        try { if (WhatsApp.isWa(sbn.packageName)) WhatsApp.removed(this, sbn) } catch (_: Throwable) {}
    }
}
