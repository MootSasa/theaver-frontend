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
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.Person
import androidx.core.graphics.drawable.IconCompat
import app.theaver.messenger.CallForegroundService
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
    const val CHANNEL_INCOMING_CALLS_NOVIB = "incoming_calls_novib_v3"
    const val CHANNEL_INCOMING_CALLS_SILENT = "incoming_calls_silent_v3"
    const val CHANNEL_INCOMING_CALLS_SILENT_NOVIB = "incoming_calls_silent_novib_v3"
    const val CALL_NOTIFICATION_ID = 77703
    const val ACTION_DECLINE_CALL = "app.theaver.messenger.notifications.DECLINE_CALL"
    const val EXTRA_CALL_ID = "call_id"
    private const val CALL_TIMEOUT_MS = 45_000L
    private const val ACCENT_GREEN = 0xFF2ECC71.toInt()
    private val VIBRATION_PATTERN = longArrayOf(0, 500, 400, 500, 400, 500, 400, 500)
    private val ALLOWED_RAW_RINGTONES = setOf("ringtone_classic", "crystal", "aurora", "pulse", "bamboo", "chime")

    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    @Volatile
    private var activeRingingCallUntilMs: Long = 0L
    private var timeoutCleanupRunnable: Runnable? = null

    fun hasActiveRingingCall(): Boolean = System.currentTimeMillis() < activeRingingCallUntilMs

    fun tagFor(callKey: String) = "call_$callKey"

    fun showFromApp(context: Context, data: Map<String, String>) {
        executor.execute { show(context, data, fromPush = false) }
    }

    private fun resolveRingtoneUri(context: Context, soundKey: String): Uri {
        val normalized = soundKey.trim().lowercase()
        if (normalized in ALLOWED_RAW_RINGTONES) {
            return Uri.parse("android.resource://${context.packageName}/raw/$normalized")
        }
        return RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)
    }

    private fun resolveCallChannel(
        context: Context,
        store: NotificationStore,
        soundKey: String,
        soundOff: Boolean,
        vibOff: Boolean,
    ): String {
        ensureChannels(context)
        if (soundOff && vibOff) return CHANNEL_INCOMING_CALLS_SILENT_NOVIB
        if (soundOff) return CHANNEL_INCOMING_CALLS_SILENT
        val normalized = soundKey.trim().lowercase()
        if (normalized in ALLOWED_RAW_RINGTONES && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            if (nm != null) {
                val id = if (vibOff) {
                    "incoming_calls_ring_${normalized}_novib_v3"
                } else {
                    "incoming_calls_ring_${normalized}_v3"
                }
                val isEn = store.locale.startsWith("en", ignoreCase = true)
                val label = if (isEn) {
                    if (vibOff) "Incoming calls ($normalized, no vibration)" else "Incoming calls ($normalized)"
                } else {
                    if (vibOff) "Входящие звонки ($normalized, без вибрации)" else "Входящие звонки ($normalized)"
                }
                val audioAttrs = AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build()
                val ch = NotificationChannel(id, label, NotificationManager.IMPORTANCE_HIGH).apply {
                    description = if (isEn) {
                        "Full-screen incoming call notifications"
                    } else {
                        "Полноэкранные уведомления о входящих звонках"
                    }
                    setSound(resolveRingtoneUri(context, normalized), audioAttrs)
                    enableVibration(!vibOff)
                    if (!vibOff) vibrationPattern = VIBRATION_PATTERN
                    lockscreenVisibility = Notification.VISIBILITY_PUBLIC
                }
                nm.createNotificationChannel(ch)
                return id
            }
        }
        return if (vibOff) CHANNEL_INCOMING_CALLS_NOVIB else CHANNEL_INCOMING_CALLS
    }

    fun ensureChannels(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
        val isEn = NotificationStore(context).locale.startsWith("en", ignoreCase = true)

        // Delete legacy channels that did not configure TYPE_RINGTONE properly.
        try { nm.deleteNotificationChannel("calls") } catch (_: Throwable) {}
        try { nm.deleteNotificationChannel("incoming_calls_v2") } catch (_: Throwable) {}

        val ringtoneUri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)
        val audioAttrs = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()

        nm.createNotificationChannel(
            NotificationChannel(
                CHANNEL_INCOMING_CALLS,
                if (isEn) "Incoming calls" else "Входящие звонки",
                NotificationManager.IMPORTANCE_HIGH,
            ).apply {
                description = if (isEn) {
                    "Full-screen incoming call notifications"
                } else {
                    "Полноэкранные уведомления о входящих звонках"
                }
                setSound(ringtoneUri, audioAttrs)
                enableVibration(true)
                vibrationPattern = VIBRATION_PATTERN
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            }
        )

        nm.createNotificationChannel(
            NotificationChannel(
                CHANNEL_INCOMING_CALLS_NOVIB,
                if (isEn) "Incoming calls (no vibration)" else "Входящие звонки (без вибрации)",
                NotificationManager.IMPORTANCE_HIGH,
            ).apply {
                description = if (isEn) {
                    "Incoming call notifications with ringtone only"
                } else {
                    "Уведомления о входящих звонках без вибрации"
                }
                setSound(ringtoneUri, audioAttrs)
                enableVibration(false)
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            }
        )

        nm.createNotificationChannel(
            NotificationChannel(
                CHANNEL_INCOMING_CALLS_SILENT,
                if (isEn) "Incoming calls (silent)" else "Входящие звонки (без мелодии)",
                NotificationManager.IMPORTANCE_HIGH,
            ).apply {
                description = if (isEn) {
                    "Incoming call notifications without ringtone"
                } else {
                    "Уведомления о входящих звонках без звука мелодии"
                }
                setSound(null, null)
                enableVibration(true)
                vibrationPattern = VIBRATION_PATTERN
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            }
        )

        nm.createNotificationChannel(
            NotificationChannel(
                CHANNEL_INCOMING_CALLS_SILENT_NOVIB,
                if (isEn) "Incoming calls (muted)" else "Входящие звонки (без звука и вибрации)",
                NotificationManager.IMPORTANCE_HIGH,
            ).apply {
                description = if (isEn) {
                    "Silent incoming call notifications"
                } else {
                    "Беззвучные уведомления о входящих звонках"
                }
                setSound(null, null)
                enableVibration(false)
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            }
        )
    }

    @SuppressLint("MissingPermission")
    fun show(context: Context, data: Map<String, String>, fromPush: Boolean) {
        val appContext = context.applicationContext
        val store = NotificationStore(appContext)
        val targetUserId = data["target_user_id"].orEmpty().trim()
        if (fromPush && !store.isKnownUser(targetUserId)) {
            return
        }

        val callId = data["call_id"].orEmpty().trim()
        val chatId = data["chat_id"].orEmpty().trim()
        val callKey = callId.ifEmpty { chatId }

        if (callKey.isNotEmpty() && store.checkAndMarkCallShown(callKey)) {
            return
        }

        val loc = data["locale"]?.trim()?.takeIf { it.isNotEmpty() } ?: store.locale
        val localeEn = loc.startsWith("en", ignoreCase = true)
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
        val fetchAuthToken = store.tokenForUser(targetUserId).ifBlank { store.authToken }
        val avatar: Bitmap = ChatNotificationRenderer.loadAvatar(
            appContext,
            store,
            avatarUrl,
            callerName,
            avatarSeed,
            deadlineMs = SystemClock.elapsedRealtime() + 3_000L,
            authTokenOverride = fetchAuthToken,
        )

        wakeScreenBriefly(appContext)
        scheduleRingTimeoutCleanup()

        val soundKey = data["sound"].orEmpty().trim()
        val soundOff = soundKey.equals("none", ignoreCase = true) || data["call_sound"] == "false"
        val vibOff = data["vibration"] == "false" || data["vibration"].equals("none", ignoreCase = true)
        val channelId = resolveCallChannel(appContext, store, soundKey, soundOff, vibOff)

        val openPayload = buildCallPayloadJson(data, callerName, isVideo, isGroup, "open_call")
        val openPendingIntent = buildActivityPendingIntent(
            appContext,
            callKey,
            openPayload,
            salt = "open",
        )
        val acceptPendingIntent = buildActivityPendingIntent(
            appContext,
            callKey,
            buildCallPayloadJson(data, callerName, isVideo, isGroup, "accept_call"),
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
        val notifExtras = Bundle().apply {
            if (callId.isNotEmpty()) putString(EXTRA_CALL_ID, callId)
            if (chatId.isNotEmpty()) putString(ChatNotificationRenderer.EXTRA_CHAT_ID, chatId)
            putString(ChatNotificationRenderer.EXTRA_TAP_PAYLOAD, openPayload)
        }
        val shouldRepeatAlert = channelId != CHANNEL_INCOMING_CALLS_SILENT_NOVIB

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
                .addExtras(notifExtras)
                .setStyle(
                    NotificationCompat.CallStyle.forIncomingCall(
                        callerPerson,
                        declinePendingIntent,
                        acceptPendingIntent,
                    ).setIsVideo(isVideo)
                )
            applyLegacyAudioFlags(appContext, builder, channelId, soundKey, vibOff)
            builder.build().also { notif ->
                if (shouldRepeatAlert) {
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
                .addExtras(notifExtras)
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
            applyLegacyAudioFlags(appContext, builder, channelId, soundKey, vibOff)
            builder.build().also { notif ->
                if (shouldRepeatAlert) {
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

    private fun scheduleRingTimeoutCleanup() {
        activeRingingCallUntilMs = System.currentTimeMillis() + CALL_TIMEOUT_MS
        mainHandler.post {
            timeoutCleanupRunnable?.let { mainHandler.removeCallbacks(it) }
            val r = Runnable {
                activeRingingCallUntilMs = 0L
                if (!CallForegroundService.isRunning) {
                    MainActivity.getCurrentActivity()?.enableCallLockScreenWakeup(false)
                }
            }
            timeoutCleanupRunnable = r
            mainHandler.postDelayed(r, CALL_TIMEOUT_MS + 500L)
        }
    }

    fun cancelCall(
        context: Context,
        callId: String,
        chatId: String,
        clearLockScreenWakeup: Boolean = true,
    ) {
        val appContext = context.applicationContext
        val store = NotificationStore(appContext)
        val targetCallId = callId.trim()
        val targetChatId = chatId.trim()

        activeRingingCallUntilMs = 0L
        mainHandler.post {
            timeoutCleanupRunnable?.let { mainHandler.removeCallbacks(it) }
            timeoutCleanupRunnable = null
        }

        if (targetCallId.isNotEmpty()) store.clearCallShown(targetCallId)
        if (targetChatId.isNotEmpty()) store.clearCallShown(targetChatId)
        if (targetCallId.isEmpty() && targetChatId.isEmpty()) store.clearCallShown("")

        try {
            val nm = appContext.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            if (nm != null) {
                if (targetCallId.isEmpty() && targetChatId.isEmpty()) {
                    nm.cancel(CALL_NOTIFICATION_ID)
                }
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
                        val extraCallId = notif.extras?.getString(EXTRA_CALL_ID).orEmpty()
                        val extraChatId = notif.extras?.getString(ChatNotificationRenderer.EXTRA_CHAT_ID).orEmpty()
                        val tapPayload = notif.extras?.getString(ChatNotificationRenderer.EXTRA_TAP_PAYLOAD)
                            ?: notif.extras?.getString("payload")
                            ?: ""
                        val shouldCancel = when {
                            targetCallId.isEmpty() && targetChatId.isEmpty() -> true
                            targetCallId.isNotEmpty() && (
                                extraCallId == targetCallId ||
                                    rawTag == tagFor(targetCallId) ||
                                    rawTag?.contains(targetCallId) == true ||
                                    tapPayload.contains("\"call_id\":\"$targetCallId\"")
                                ) -> true
                            targetChatId.isNotEmpty() && (
                                extraChatId == targetChatId ||
                                    rawTag == tagFor(targetChatId) ||
                                    rawTag == "call_chat_$targetChatId" ||
                                    tapPayload.contains("\"chat_id\":\"$targetChatId\"")
                                ) -> true
                            else -> false
                        }
                        if (shouldCancel) {
                            if (rawTag != null) nm.cancel(rawTag, id) else nm.cancel(id)
                        }
                    }
                }
            }
        } catch (_: Throwable) {}

        if (clearLockScreenWakeup && !CallForegroundService.isRunning) {
            MainActivity.getCurrentActivity()?.enableCallLockScreenWakeup(false)
        }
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
        context: Context,
        builder: NotificationCompat.Builder,
        channelId: String,
        soundKey: String,
        vibOff: Boolean,
    ) {
        when (channelId) {
            CHANNEL_INCOMING_CALLS_SILENT -> {
                builder.setSound(null)
                if (vibOff) builder.setVibrate(longArrayOf(0L)) else builder.setVibrate(VIBRATION_PATTERN)
            }
            CHANNEL_INCOMING_CALLS_SILENT_NOVIB -> {
                builder.setSilent(true)
            }
            CHANNEL_INCOMING_CALLS_NOVIB -> {
                builder.setSound(resolveRingtoneUri(context, soundKey))
                builder.setVibrate(longArrayOf(0L))
            }
            else -> {
                builder.setSound(resolveRingtoneUri(context, soundKey))
                if (vibOff) builder.setVibrate(longArrayOf(0L)) else builder.setVibrate(VIBRATION_PATTERN)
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
        payloadJson: String,
        salt: String,
    ): PendingIntent {
        val intent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_SINGLE_TOP or
                Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra("is_incoming_call", true)
            putExtra(ChatNotificationRenderer.EXTRA_TAP_PAYLOAD, payloadJson)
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
