package com.telesia.app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.net.Uri
import android.os.Build

/**
 * Calm system notifications (docs/notifications.md): Telesia's own results and the silent running line. The old
 * Bots/Teams/Calls channels are retired (Notifier.RETIRED) so only the channels in use remain on the phone.
 */
object Notifier {
    /** Agent: Telesia's own results (its chats, its scheduled tasks). */
    const val TASKS = "telesia_agent_v3"
    const val AGENT = TASKS
    /** Ids from before the calm chime: deleted on start. */
    private val RETIRED = arrayOf(
        "telesia_tasks", "telesia_tasks_v2", "telesia_bot_msgs",
        "telesia_agent_v2", "telesia_bots_v2", "telesia_teams_v2", "telesia_teams_needs_v2", "telesia_asks",
        "telesia_bots_v3", "telesia_teams_v3", "telesia_teams_needs_v3", "telesia_bot_calls"
    )
    const val WAKE = "telesia_wake"
    /** Everyday "done" results: silent, no pop-up. */
    const val QUIET = "telesia_quiet"
    /** Work running with Telesia closed: silent, low, no badge. */
    const val WORK = "telesia_work_v2"
    /** A running task waits for the user's OK: pops up so the ask is never hidden. */
    const val ASKS = "telesia_asks_v3"

    /** Telesia red: the agent's accent. */
    val AGENT_RED: Int = 0xFFC2361B.toInt()

    private fun chimeUri(ctx: Context): Uri = Uri.parse("android.resource://" + ctx.packageName + "/" + R.raw.telesia_chime)

    private fun soundAttrs(): AudioAttributes = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_NOTIFICATION)
        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
        .build()

    private fun chimed(ctx: Context, id: String, name: String, importance: Int, about: String): NotificationChannel =
        NotificationChannel(id, name, importance).apply {
            description = about
            setSound(chimeUri(ctx), soundAttrs())
            enableVibration(true)
            vibrationPattern = longArrayOf(0, 14, 110, 22)
            enableLights(false)
        }

    fun ensureChannels(ctx: Context) {
        if (Build.VERSION.SDK_INT < 26) return
        val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        for (old in RETIRED) {
            try { nm.deleteNotificationChannel(old) } catch (_: Exception) {}
        }
        nm.createNotificationChannel(chimed(ctx, AGENT, "Telesia", NotificationManager.IMPORTANCE_DEFAULT,
            "Telesia's own results: a task finished, a scheduled task's result"))
        nm.createNotificationChannel(
            NotificationChannel(WORK, "Background work", NotificationManager.IMPORTANCE_LOW).apply {
                description = "Shown quietly while a scheduled task works with Telesia closed"
                setSound(null, null)
                enableVibration(false)
                setShowBadge(false)
            }
        )
        nm.createNotificationChannel(
            NotificationChannel(QUIET, "Finished tasks", NotificationManager.IMPORTANCE_LOW).apply {
                description = "A quiet line when a task finishes while you are away"
                setSound(null, null)
                enableVibration(false)
                setShowBadge(true)
            }
        )
        nm.createNotificationChannel(
            NotificationChannel(ASKS, "Needs your OK", NotificationManager.IMPORTANCE_HIGH).apply {
                description = "When a task waits for your OK while you are in another app"
                setSound(
                    Uri.parse("android.resource://" + ctx.packageName + "/" + R.raw.telesia_done),
                    soundAttrs()
                )
                enableVibration(true)
                vibrationPattern = longArrayOf(0, 14, 110, 22)
                enableLights(false)
            }
        )
        nm.createNotificationChannel(
            NotificationChannel(WAKE, "Hello Telesia", NotificationManager.IMPORTANCE_MIN).apply {
                description = "Shown while Telesia listens for its name"
                setShowBadge(false)
                setSound(null, null)
            }
        )
    }

    fun openIntent(ctx: Context, payload: String, req: Int): PendingIntent {
        val i = Intent(ctx, MainActivity::class.java)
        i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        i.putExtra("telesia_payload", payload)
        return PendingIntent.getActivity(ctx, req, i, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    }

    @Suppress("DEPRECATION")
    fun builder(ctx: Context, channel: String): Notification.Builder =
        if (Build.VERSION.SDK_INT >= 26) Notification.Builder(ctx, channel) else Notification.Builder(ctx)

    /** A quiet notification: one plain line that says what matters. Never the full reply. */
    fun task(ctx: Context, id: Int, title: String, body: String, payload: String, kind: String = "done") {
        ensureChannels(ctx)
        val prefs = ctx.getSharedPreferences("telesia_notes", Context.MODE_PRIVATE)
        if (kind == "paused") {
            // "Listening is paused" at most once every 6 hours.
            val last = prefs.getLong("paused_at", 0L)
            if (System.currentTimeMillis() - last < 6 * 3600_000L) return
            prefs.edit().putLong("paused_at", System.currentTimeMillis()).apply()
        }
        val loud = kind == "scheduled" || kind == "attention" || kind == "approval"
        var line = (if (body.isNotBlank()) body else title).replace(Regex("\\s+"), " ").trim()
        if (line.length > 110) line = line.substring(0, 108).trimEnd() + "…"
        val b = builder(ctx, if (kind == "approval") ASKS else if (loud) TASKS else QUIET)
            .setSmallIcon(R.drawable.ic_stat_telesia)
            .setColor(AGENT_RED)
            // One plain line that says what matters ("Your image is ready"). No big custom card.
            .setContentTitle(line)
            .setOnlyAlertOnce(true)
            .setAutoCancel(true)
            .setShowWhen(true)
            .setGroup("telesia_tasks")
            .setCategory(Notification.CATEGORY_STATUS)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setContentIntent(openIntent(ctx, payload, id))
        // On the lock screen show only the brand, never what the task was about.
        b.setPublicVersion(
            builder(ctx, TASKS)
                .setSmallIcon(R.drawable.ic_stat_telesia)
                .setColor(0xFF17150F.toInt())
                .setContentTitle("Telesia")
                .setContentText("Something is ready for you.")
                .build()
        )
        val n = b.build()
        val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        try {
            nm.notify(id, n)
        } catch (_: SecurityException) {
        }
    }

    /** The inline Reply field: the typed text goes to AlarmReceiver ("reply_to" = the payload), even with Telesia closed. */
    private fun replyAction(ctx: Context, id: Int, payload: String, name: String): Notification.Action {
        val input = android.app.RemoteInput.Builder("reply_text").setLabel("Reply to $name").build()
        val flags = if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE
        else PendingIntent.FLAG_UPDATE_CURRENT
        val pi = PendingIntent.getBroadcast(
            ctx, id + 50_000,
            Intent(ctx, AlarmReceiver::class.java).putExtra("reply_to", payload).putExtra("note", id).putExtra("name", name),
            flags
        )
        return Notification.Action.Builder(android.graphics.drawable.Icon.createWithResource(ctx, R.drawable.ic_stat_telesia), "Reply", pi)
            .addRemoteInput(input).build()
    }

    private fun post(ctx: Context, id: Int, n: Notification) {
        val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        try {
            nm.notify(id, n)
        } catch (_: SecurityException) {
        }
    }

    /**
     * Telesia's own result ("Telesia", red). [body] is the short summary Dart made (1 to 3 lines). [reply] adds an
     * inline Reply; [high] pops up (it needs the owner).
     */
    fun from(
        ctx: Context, id: Int, channel: String, title: String, body: String, payload: String,
        reply: Boolean, initial: String, color: Int, high: Boolean
    ) {
        ensureChannels(ctx)
        var text = body.trim()
        if (text.length > 300) text = text.substring(0, 298).trimEnd() + "…"
        var first = text
        val nl = text.indexOf('\n')
        if (nl > 0) first = text.substring(0, nl).trim()
        val ch = if (high) ASKS else channel
        val name = if (title.isBlank()) "Telesia" else title
        val b = builder(ctx, ch)
            .setSmallIcon(R.drawable.ic_stat_telesia)
            .setColor(AGENT_RED)
            .setContentTitle(name)
            .setContentText(first)
            .setStyle(Notification.BigTextStyle().bigText(text))
            .setAutoCancel(true)
            .setShowWhen(true)
            .setCategory(Notification.CATEGORY_MESSAGE)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setGroup("telesia_agent")
            .setContentIntent(openIntent(ctx, payload, id))
        if (reply && payload.isNotEmpty()) b.addAction(replyAction(ctx, id, payload, name))
        b.setPublicVersion(
            builder(ctx, ch).setSmallIcon(R.drawable.ic_stat_telesia).setColor(AGENT_RED)
                .setContentTitle(name).setContentText("Something is ready for you.").build()
        )
        post(ctx, id, b.build())
    }

    /** Removes one posted notification by its id (an approval card that is no longer waiting). */
    fun cancelNotice(ctx: Context, id: Int) {
        val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        try { nm.cancel(id) } catch (_: Throwable) {}
    }

    /** Back in the app: clear the result notifications (never the running-task or wake-word ones). */
    fun clearTasks(ctx: Context) {
        val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        try {
            if (Build.VERSION.SDK_INT >= 26) {
                for (s in nm.activeNotifications) {
                    val ch = s.notification.channelId
                    if (ch == TASKS || ch == QUIET) nm.cancel(s.tag, s.id)
                }
            }
        } catch (_: Throwable) {}
    }
}
