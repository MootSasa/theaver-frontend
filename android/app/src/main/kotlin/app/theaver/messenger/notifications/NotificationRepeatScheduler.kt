package app.theaver.messenger.notifications

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import android.util.Log

/**
 * Schedules background-surviving repeat reminders for unread chat notifications on Android.
 *
 * Uses battery-friendly inexact alarms (`setAndAllowWhileIdle` on API 23+) targeting
 * [NotificationActionReceiver] with [ACTION_REPEAT], so repeats still fire even after the
 * Flutter process has been backgrounded or evicted — and are immediately cancelled when
 * the chat is read, opened, dismissed, or when repeat reminders are turned off.
 */
object NotificationRepeatScheduler {
    private const val TAG = "NotifRepeatScheduler"
    const val ACTION_REPEAT = "app.theaver.messenger.notifications.REPEAT_REMINDER"
    const val EXTRA_ATTEMPT = "repeat_attempt"
    const val MAX_ATTEMPTS = 5

    fun schedule(
        context: Context,
        chatId: String,
        intervalMinutes: Int,
        attempt: Int = 1,
    ) {
        if (chatId.isEmpty() || intervalMinutes <= 0 || attempt > MAX_ATTEMPTS) {
            cancel(context, chatId)
            return
        }
        val appContext = context.applicationContext
        val am = appContext.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
        val triggerAtMs = System.currentTimeMillis() + intervalMinutes * 60_000L
        val pi = repeatPendingIntent(appContext, chatId, attempt, create = true) ?: return
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAtMs, pi)
            } else {
                am.set(AlarmManager.RTC_WAKEUP, triggerAtMs, pi)
            }
        } catch (e: Throwable) {
            Log.w(TAG, "schedule repeat failed for chat $chatId: ${e.message}")
        }
    }

    fun cancel(context: Context, chatId: String) {
        if (chatId.isEmpty()) return
        val appContext = context.applicationContext
        val am = appContext.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
        val pi = repeatPendingIntent(appContext, chatId, attempt = 1, create = false) ?: return
        try {
            am.cancel(pi)
            pi.cancel()
        } catch (_: Throwable) {}
    }

    fun cancelAll(context: Context, chatIds: Collection<String>) {
        chatIds.forEach { cancel(context, it) }
    }

    private fun repeatPendingIntent(
        context: Context,
        slotKey: String,
        attempt: Int,
        create: Boolean,
    ): PendingIntent? {
        val chatId = ChatNotificationRenderer.extractChatId(slotKey)
        val intent = Intent(context, NotificationActionReceiver::class.java).apply {
            action = ACTION_REPEAT
            putExtra(ChatNotificationRenderer.EXTRA_CHAT_ID, chatId)
            putExtra(ChatNotificationRenderer.EXTRA_SLOT_KEY, slotKey)
            putExtra(EXTRA_ATTEMPT, attempt)
        }
        val baseFlags = if (create) PendingIntent.FLAG_UPDATE_CURRENT else PendingIntent.FLAG_NO_CREATE
        val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            baseFlags or PendingIntent.FLAG_IMMUTABLE
        } else {
            baseFlags
        }
        val reqCode = ((slotKey.hashCode() * 31 + ACTION_REPEAT.hashCode()) and 0x7fffffff)
        return PendingIntent.getBroadcast(context, reqCode, intent, flags)
    }
}
