package app.theaver.messenger.notifications

import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.os.Build
import android.os.PowerManager
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.Person
import androidx.core.graphics.drawable.IconCompat
import app.theaver.messenger.MainActivity
import app.theaver.messenger.R
import org.json.JSONObject
import java.util.concurrent.Executors

/**
 * Native incoming-call notification renderer for Android.
 *
 * Uses `NotificationCompat.CallStyle.forIncomingCall` with a proper
 * `TYPE_RINGTONE` notification channel (`incoming_calls_v3`), full-screen
 * intent on locked screens, native "Отклонить" handling even when the app
 * process was cold-started by FCM/HMS, and unified dedup/cancellation with
 * Flutter's WebSocket path.
 */
object CallNotificationRenderer {

    private const val TAG = "CallNotifRenderer"
    const val CHANNEL_INCOMING_CALLS = "incoming_calls_v3"
    const val CHANNEL_INCOMING_CALLS_SILENT = "incoming_calls_silent_v3"
    const val CHANNEL_INCOMING_CALLS_SILENT_NOVIB = "incoming_calls_silent_novib_v3"
    const val CALL_NOTIFICATION_ID = 77703
    const val ACTION_DECLINE_CALL = "app.theaver.messenger.notifications.DECLINE_CALL"
    const val EXTRA_CALL_ID = "call_id"
    private const val CALL_TIMEOUT_MS = 45_000L
    private const val ACCENT_GREEN = 0xFF2ECC71.toInt()
    private val VIBRATION_PATTERN = longArrayOf(0, 500, 400, 500, 400, 500, 400, 500)

    private val executor = Executors.newSingleThreadExecutor()

    fun tagFor(callKey: String) = "call_$callKey"

    fun showFromApp(context: Context, data: Map<String, String>) {
        executor.execute { show(context, data, fromPush = false) }
    }

    fun ensureChannels(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return

        // Delete legacy channels that did not configure TYPE_RINGTONE properly.
        try { nm.deleteNotificationChannel("calls") } catch (_: Throwable) {}
        try { nm.deleteNotificationChannel("incoming_calls_v2") } catch (_: Throwable) {}

        val ringtoneUri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)
        val audioAttrs = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()

        if (nm.getNotificationChannel(CHANNEL_INCOMING_CALLS) == null) {
            val ch = NotificationChannel(
                CHANNEL_INCOMING_CALLS,
                "Входящие звонки",
                NotificationManager.IMPORTANCE_MAX,
            ).apply {
                description = "Полноэкранные уведомления о входящих звонках"
                setSound(ringtoneUri, audioAttrs)
                enableVibration(true)
                vibrationPattern = VIBRATION_PATTERN
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            }
            nm.createNotificationChannel(ch)
        }

        if (nm.getNotificationChannel(CHANNEL_INCOMING_CALLS_SILENT) == null) {
            val ch = NotificationChannel(
                CHANNEL_INCOMING_CALLS_SILENT,
                "Входящие звонки (без мелодии)",
                NotificationManager.IMPORTANCE_MAX,
            ).apply {
                description = "Уведомления о входящих звонках без звука мелодии"
                setSound(null, null)
                enableVibration(true)
                vibrationPattern = VIBRATION_PATTERN
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            }
            nm.createNotificationChannel(ch)
        }

        if (nm.getNotificationChannel(CHANNEL_INCOMING_CALLS_SILENT_NOVIB) == null) {
            val ch = NotificationChannel(
                CHANNEL_INCOMING_CALLS_SILENT_NOVIB,
                "Входящие звонки (без звука и вибрации)",
                NotificationManager.IMPORTANCE_MAX,
            ).apply {
                description = "Беззвучные уведомления о входящих звонках"
                setSound(null, null)
                enableVibration(false)
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            }
            nm.createNotificationChannel(ch)
        }
    }

    @SuppressLint("MissingPermission")
    fun show(context: Context, data: Map<String, String>, fromPush: Boolean) {
        val appContext = context.applicationContext
        val callId = data["call_id"].orEmpty().trim()
        val chatId = data["chat_id"].orEmpty().trim()
        val callKey = callId.ifEmpty { chatId }

        val store = NotificationStore(appContext)
        if (callKey.isNotEmpty() && store.checkAndMarkCallShown(callKey)) {
            return
        }

        val localeEn = data["locale"]?.startsWith("en", ignoreCase = true) == true
        val callerName = sequenceOf(
            data["caller_name"],
            data["chat_name"],
        ).mapNotNull { it?.trim()?.takeIf(String::isNotEmpty) }.firstOrNull()
            ?: if (localeEn) "Incoming call" else "Входящий звонок"

        val callerId = data["caller_id"].orEmpty().trim()
        val avatarUrl = sequenceOf(
            data["caller_avatar"],
            data["avatar_url"],
        ).mapNotNull { it?.trim()?.takeIf(String::isNotEmpty) }.firstOrNull().orEmpty()

        val isVideo = data["is_video"] == "true" ||
            data["call_type"] == "video" ||
            data["video_enabled"] == "true"
        val isGroup = data["chat_type"] == "group" ||
            data["chat_type"] == "supergroup" ||
            data["is_group"] == "true"

        val title = if (localeEn) {
            when {
                isVideo && isGroup -> "Group video call"
                isVideo -> "Incoming video call"
                isGroup -> "Group call"
                else -> "Incoming call"
            }
        } else {
            when {
                isVideo && isGroup -> "Групповой видеозвонок"
                isVideo -> "Входящий видеозвонок"
                isGroup -> "Групповой звонок"
                else -> "Входящий звонок"
            }
        }
        val body = if (localeEn) "$callerName is calling you" else "$callerName звонит вам"

        val avatarSeed = callerId.ifEmpty { chatId.ifEmpty { callerName } }
        val avatar: Bitmap = ChatNotificationRenderer.loadAvatar(
            appContext,
            store,
            avatarUrl,
            callerName,
            avatarSeed,
        )

        wakeScreenBriefly(appContext)

        val soundOff = data["sound"].equals("none", ignoreCase = true)
        val vibOff = data["vibration"] == "false"
        val channelId = when {
            soundOff && vibOff -> CHANNEL_INCOMING_CALLS_SILENT_NOVIB
            soundOff -> CHANNEL_INCOMING_CALLS_SILENT
            else -> CHANNEL_INCOMING_CALLS
        }
        ensureChannels(appContext)

        val openPendingIntent = buildActivityPendingIntent(
            appContext,
            callKey,
            data,
            callerName,
            isVideo,
            isGroup,
            action = "open_call",
            salt = "open",
        )
        val acceptPendingIntent = buildActivityPendingIntent(
            appContext,
            callKey,
            data,
            callerName,
            isVideo,
            isGroup,
            action = "accept_call",
            salt = "accept",
        )
        val declinePendingIntent = buildDeclineBroadcastPendingIntent(
            appContext,
            callId,
            chatId,
            callKey,
            data,
            callerName,
            isVideo,
            isGroup,
        )

        val callerPerson = Person.Builder()
            .setName(callerName)
            .setIcon(IconCompat.createWithBitmap(avatar))
            .setImportant(true)
            .build()

        val tag = tagFor(callKey)
        val nm = NotificationManagerCompat.from(appContext)

        val primaryNotification: Notification? = try {
            val builder = NotificationCompat.Builder(appContext, channelId)
                .setSmallIcon(R.drawable.ic_notification)
                .setColor(ACCENT_GREEN)
                .setLargeIcon(avatar)
                .setContentTitle(title)
                .setContentText(body)
                .setCategory(NotificationCompat.CATEGORY_CALL)
                .setPriority(NotificationCompat.PRIORITY_MAX)
                .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                .setOngoing(true)
                .setAutoCancel(false)
                .setTimeoutAfter(CALL_TIMEOUT_MS)
                .setContentIntent(openPendingIntent)
                .setFullScreenIntent(openPendingIntent, true)
                .setStyle(
                    NotificationCompat.CallStyle.forIncomingCall(
                        callerPerson,
                        declinePendingIntent,
                        acceptPendingIntent,
                    ).setIsVideo(isVideo)
                )
            applyLegacyAudioFlags(builder, channelId, vibOff)
            builder.build().also { notif ->
                if (channelId == CHANNEL_INCOMING_CALLS) {
                    notif.flags = notif.flags or Notification.FLAG_INSISTENT
                }
            }
        } catch (e: Throwable) {
            Log.w(TAG, "CallStyle build failed (${e.message}), falling back to standard notification")
            null
        }

        val notification = primaryNotification ?: run {
            val builder = NotificationCompat.Builder(appContext, channelId)
                .setSmallIcon(R.drawable.ic_notification)
                .setColor(ACCENT_GREEN)
                .setLargeIcon(avatar)
                .setContentTitle(title)
                .setContentText(body)
                .setCategory(NotificationCompat.CATEGORY_CALL)
                .setPriority(NotificationCompat.PRIORITY_MAX)
                .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                .setOngoing(true)
                .setAutoCancel(false)
                .setTimeoutAfter(CALL_TIMEOUT_MS)
                .setContentIntent(openPendingIntent)
                .setFullScreenIntent(openPendingIntent, true)
                .addAction(
                    R.drawable.ic_notification,
                    if (localeEn) "Accept" else "Принять",
                    acceptPendingIntent,
                )
                .addAction(
                    R.drawable.ic_notification,
                    if (localeEn) "Decline" else "Отклонить",
                    declinePendingIntent,
                )
            applyLegacyAudioFlags(builder, channelId, vibOff)
            builder.build().also { notif ->
                if (channelId == CHANNEL_INCOMING_CALLS) {
                    notif.flags = notif.flags or Notification.FLAG_INSISTENT
                }
            }
        }

        try {
            nm.notify(tag, CALL_NOTIFICATION_ID, notification)
        } catch (e: SecurityException) {
            Log.w(TAG, "Missing notification permission for incoming call (fromPush=$fromPush): ${e.message}")
        } catch (e: Throwable) {
            Log.w(TAG, "Failed to post incoming call notification: ${e.message}")
        }
    }

    fun cancelCall(context: Context, callId: String, chatId: String) {
        val appContext = context.applicationContext
        val store = NotificationStore(appContext)
        val targetCallId = callId.trim()
        val targetChatId = chatId.trim()

        if (targetCallId.isNotEmpty()) store.clearCallShown(targetCallId)
        if (targetChatId.isNotEmpty()) store.clearCallShown(targetChatId)
        if (targetCallId.isEmpty() && targetChatId.isEmpty()) store.clearCallShown("")

        try {
            val nm = appContext.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            if (nm != null) {
                nm.cancel(CALL_NOTIFICATION_ID)
                if (targetCallId.isNotEmpty()) {
                    nm.cancel(tagFor(targetCallId), CALL_NOTIFICATION_ID)
                    nm.cancel(targetCallId.hashCode())
                }
                if (targetChatId.isNotEmpty()) {
                    nm.cancel(tagFor(targetChatId), CALL_NOTIFICATION_ID)
                    nm.cancel(("call_$targetChatId").hashCode())
                }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                    for (sbn in nm.activeNotifications) {
                        val id = sbn.id
                        if (id == 77701 || id == 77702) continue
                        val notif = sbn.notification ?: continue
                        val category = notif.category
                        val chId = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) notif.channelId else null
                        if (category != Notification.CATEGORY_CALL &&
                            chId != "calls" &&
                            chId?.startsWith("incoming_calls") != true
                        ) {
                            continue
                        }
                        val rawTag = sbn.tag
                        val tapPayload = notif.extras?.getString(ChatNotificationRenderer.EXTRA_TAP_PAYLOAD)
                            ?: notif.extras?.getString("payload")
                            ?: ""
                        val shouldCancel = when {
                            targetCallId.isEmpty() && targetChatId.isEmpty() -> true
                            targetCallId.isNotEmpty() &&
                                (rawTag == tagFor(targetCallId) || rawTag?.contains(targetCallId) == true || tapPayload.contains(targetCallId)) -> true
                            targetChatId.isNotEmpty() &&
                                (rawTag == tagFor(targetChatId) || rawTag == "call_chat_$targetChatId" || tapPayload.contains("\"chat_id\":\"$targetChatId\"")) -> true
                            else -> true
                        }
                        if (shouldCancel) {
                            if (rawTag != null) nm.cancel(rawTag, id) else nm.cancel(id)
                        }
                    }
                }
            }
        } catch (_: Throwable) {}

        MainActivity.getCurrentActivity()?.enableCallLockScreenWakeup(false)
    }

    private fun wakeScreenBriefly(context: Context) {
        try {
            MainActivity.getCurrentActivity()?.enableCallLockScreenWakeup(true)
            val pm = context.getSystemService(Context.POWER_SERVICE) as? PowerManager ?: return
            if (!pm.isInteractive) {
                @Suppress("DEPRECATION")
                val wl = pm.newWakeLock(
                    PowerManager.FULL_WAKE_LOCK or
                        PowerManager.ACQUIRE_CAUSES_WAKEUP or
                        PowerManager.ON_AFTER_RELEASE,
                    "Theaver::IncomingCallScreenWakeLock",
                )
                wl.acquire(10_000L)
            }
        } catch (_: Throwable) {}
    }

    private fun applyLegacyAudioFlags(
        builder: NotificationCompat.Builder,
        channelId: String,
        vibOff: Boolean,
    ) {
        when (channelId) {
            CHANNEL_INCOMING_CALLS -> {
                builder.setSound(RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE))
                builder.setVibrate(VIBRATION_PATTERN)
            }
            CHANNEL_INCOMING_CALLS_SILENT -> {
                builder.setSound(null)
                if (vibOff) builder.setVibrate(longArrayOf(0L)) else builder.setVibrate(VIBRATION_PATTERN)
            }
            else -> {
                builder.setSilent(true)
            }
        }
    }

    private fun buildCallPayloadJson(
        data: Map<String, String>,
        callerName: String,
        isVideo: Boolean,
        isGroup: Boolean,
        action: String,
    ): String = JSONObject().apply {
        data.forEach { (k, v) -> if (v.isNotEmpty()) put(k, v) }
        put("type", "incoming_call")
        put("action", action)
        put("caller_name", callerName)
        put("is_video", isVideo)
        put("is_group", isGroup)
    }.toString()

    private fun buildActivityPendingIntent(
        context: Context,
        callKey: String,
        data: Map<String, String>,
        callerName: String,
        isVideo: Boolean,
        isGroup: Boolean,
        action: String,
        salt: String,
    ): PendingIntent {
        val intent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_SINGLE_TOP or
                Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra("is_incoming_call", true)
            putExtra(
                ChatNotificationRenderer.EXTRA_TAP_PAYLOAD,
                buildCallPayloadJson(data, callerName, isVideo, isGroup, action),
            )
        }
        val reqCode = ("$callKey:$salt").hashCode()
        val piFlags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        return PendingIntent.getActivity(context, reqCode, intent, piFlags)
    }

    private fun buildDeclineBroadcastPendingIntent(
        context: Context,
        callId: String,
        chatId: String,
        callKey: String,
        data: Map<String, String>,
        callerName: String,
        isVideo: Boolean,
        isGroup: Boolean,
    ): PendingIntent {
        val intent = Intent(context, NotificationActionReceiver::class.java).apply {
            action = ACTION_DECLINE_CALL
            putExtra(EXTRA_CALL_ID, callId)
            putExtra(ChatNotificationRenderer.EXTRA_CHAT_ID, chatId)
            putExtra(
                ChatNotificationRenderer.EXTRA_TAP_PAYLOAD,
                buildCallPayloadJson(data, callerName, isVideo, isGroup, "decline_call"),
            )
        }
        val reqCode = ("$callKey:decline").hashCode()
        val piFlags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        return PendingIntent.getBroadcast(context, reqCode, intent, piFlags)
    }
}
